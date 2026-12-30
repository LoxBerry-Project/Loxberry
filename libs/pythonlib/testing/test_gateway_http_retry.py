#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
test_gateway_http_retry.py - offline test: MQTT Gateway V2 sends a value again
if the Miniserver did not answer or answered with a server error (HTTP 5xx).

Runs the real send worker functions against a fake send_http() and a fake
clock. Needs neither broker nor Miniserver nor aiomqtt/aiohttp.

Usage: python3 libs/pythonlib/testing/test_gateway_http_retry.py [path/to/mqtt_gateway.py]
"""

import asyncio
import importlib.util
import os
import sys
import tempfile
import types

HERE = os.path.dirname(os.path.abspath(__file__))
GATEWAY = (sys.argv[1] if len(sys.argv) > 1
           else os.path.normpath(os.path.join(HERE, "..", "..", "..", "sbin", "mqtt_gateway.py")))


def load_gateway():
	for name in ("aiomqtt", "aiohttp"):
		try:
			__import__(name)
		except ImportError:
			mod = types.ModuleType(name)
			mod.ClientSession = object
			mod.Client = object
			sys.modules[name] = mod
	os.environ["LBSCONFIG"] = tempfile.mkdtemp()
	saved_argv = sys.argv
	sys.argv = [GATEWAY]
	try:
		spec = importlib.util.spec_from_file_location("mqtt_gateway_under_test", GATEWAY)
		gw = importlib.util.module_from_spec(spec)
		spec.loader.exec_module(gw)
	finally:
		sys.argv = saved_argv
	return gw


gw = load_gateway()
failures = 0
clock = [100000.0]
sent = []       # (vi, value) of every HTTP request
udp = []        # all UDP pairs
answer = {}     # vi -> HTTP status, "*" is the default


def check(name, got, expected):
	global failures
	if got == expected:
		print(f"ok   {name}")
	else:
		failures += 1
		print(f"FAIL {name}: expected {expected!r}, got {got!r}")


async def fake_send_http(session, ms, vi, value):
	sent.append((vi, value))
	status = answer.get(vi, answer["*"])
	return status == 200, status


class Clock:
	"""time module for the gateway, monotonic() is under the test's control"""
	def __getattr__(self, name):
		return getattr(Clock.real, name)

	def monotonic(self):
		return clock[0]


Clock.real = gw.time
gw.time = Clock()
gw.send_http = fake_send_http
gw.send_udp_bundled = lambda host, port, pairs: udp.extend(pairs) or [True] * len(pairs)
gw.ms_mem_tick = lambda *a, **k: None


def setup(status, use_udp=False):
	gw._fw_reset_state()
	gw._cache.clear()
	# a resend drops everything that is not subscribed
	gw._subscriptions = gw.parse_subscriptions(
		{"Subscriptions": [{"Id": f"vi{i}"} for i in range(20)]})
	gw._latest_seq.clear()
	gw._ms_queues.clear()
	gw._ms_queues["1"] = asyncio.Queue()
	gw._use_http, gw._use_udp = True, use_udp
	gw._reset_delay_ms = 0
	gw._miniservers = {"1": {"fulluri": "http://ms", "headers": {"Authorization": "old"},
	                         "ipaddress": "127.0.0.1", "use_https": False}}
	sent.clear()
	udp.clear()
	answer.clear()
	answer["*"] = status


async def drain():
	"""Work off the queue like ms_worker()"""
	q = gw._ms_queues["1"]
	ev = asyncio.Event()
	for _ in range(3):
		while not q.empty():
			job = q.get_nowait()
			if job["type"] == "reset":
				await gw._process_reset(None, "1", job, ev)
			else:
				await gw._process_sends(None, "1", q, job, ev)
		for _ in range(5):
			await asyncio.sleep(0)   # delayed reset jobs


async def values(*pairs, pulse=False, noncached=False):
	sends, seqs = [], {}
	for vi, value in pairs:
		sends.append((vi, vi, value, ["1"], pulse or noncached, pulse))
		seqs[vi] = gw._latest_seq[("1", vi)] = gw._next_seq()
	gw._ms_queues["1"].put_nowait({"type": "sends", "sends": sends, "seqs": seqs,
	                               "received_at": 0.0, "received_ts": ""})
	await drain()


async def after(seconds):
	"""Let time pass with one round of the housekeeping per second"""
	for _ in range(seconds):
		clock[0] += 1
		gw.fw_flush_deferred(clock[0])
		await drain()


async def main():
	many = [(f"vi{i}", "1") for i in range(20)]

	for status in (None, 500, 503):
		setup(200)
		await values(*[(vi, "0") for vi, _ in many])
		answer["*"] = status
		await values(*many)
		sent.clear()
		times = []
		for second in range(1, 201):
			n = len(sent)
			await after(1)
			if len(sent) > n:
				times.append((second, len(sent) - n))
		check(f"{status}: only one value tries, after 5, 15 and then every 60 s",
		      times, [(5, 1), (20, 1), (80, 1), (140, 1), (200, 1)])
		check(f"{status}: each try uses another input", len({vi for vi, _ in sent}), 5)
		answer["*"] = 200
		sent.clear()
		await after(62)
		check(f"{status}: back again, every value arrives exactly once", sorted(sent), sorted(many))
		check(f"{status}: nothing is left waiting", gw._guard("1").retry, {})
		sent.clear()
		await values(("vi3", "1"))
		check(f"{status}: an arrived value counts as sent", sent, [])

	setup(None)
	await values(("a", "1"), ("b", "1"))
	answer["*"] = 200
	await values(("c", "1"))
	sent.clear()
	await after(1)
	check("any value that arrives lets the others follow at once", sorted(sent), [("a", "1"), ("b", "1")])

	setup(None)
	await values(("a", "1"))
	await values(("a", "2"))
	answer["*"] = 200
	sent.clear()
	await after(120)
	check("only the newest value is sent again", sent, [("a", "2")])

	setup(None)
	await values(("a", "1"))
	answer["*"] = 200
	await values(("a", "2"))
	sent.clear()
	await after(120)
	check("a waiting value never follows a newer one that arrived", sent, [])

	setup(200)
	await values(("a", "1"))
	answer["*"] = None
	await values(("a", "2"))
	answer["*"] = 200
	sent.clear()
	await values(("a", "1"))
	await after(120)
	check("back to the old value: it is sent, the 2 may have arrived", sent, [("a", "1")])

	setup(None)
	await values(("a", "1"))
	gw._latest_seq[("1", "a")] = seq = gw._next_seq()
	answer["*"] = 200
	clock[0] += 5
	sent.clear()
	gw._ms_queues["1"].put_nowait({"type": "sends", "seqs": {"a": seq},
	                               "sends": [("a", "a", "2", ["1"], False, False)]})
	gw.fw_flush_deferred(clock[0])
	await drain()
	check("nor one that is still in the queue", sent, [("a", "2")])

	# One input that always fails while the miniserver answers
	setup(200)
	answer["broken"] = 500
	await values(("broken", "1"), ("free", "0"))
	n_free, times = 0, []
	for second in range(1, 3001):
		n = len([1 for vi, _ in sent if vi == "broken"])
		if second % 3 == 0:
			await values(("free", str(second)))
			n_free += 1
		await after(1)
		if len([1 for vi, _ in sent if vi == "broken"]) > n:
			times.append(second)
	check("a broken input does not hold back the others",
	      len([1 for vi, _ in sent if vi == "free"]), n_free + 1)
	check("a broken input tries at growing intervals", len(times) <= 8, True)
	check("up to every 15 min", times[-1] - times[-2], 900)

	setup(200)
	await values(("broken", "0"), ("free", "0"))
	answer["*"] = 503
	await values(("broken", "1"), ("free", "1"))
	answer.update({"broken": 503, "*": 200})
	sent.clear()
	await after(120)
	check("a broken input does not keep a waiting value from its try", ("free", "1") in sent, True)

	# Pulses and inputs without cache
	for status in (None, 503):
		setup(status)
		await values(("taster", "1"), pulse=True)
		answer["*"] = 200
		await values(("free", "1"))
		sent.clear()
		await after(300)
		check(f"{status}: a pulse is never repeated, only its 0", sent, [("taster", "0")])
		setup(status)
		await values(("event", "single"), noncached=True)
		answer["*"] = 200
		sent.clear()
		await after(300)
		check(f"{status}: an input without cache is never repeated", sent, [])

	setup(200)
	real = gw.send_http

	async def zero_lost(session, ms, vi, value):
		await real(session, ms, vi, value)
		return (False, None) if value == "0" else (True, 200)
	gw.send_http = zero_lost
	await values(("taster", "1"), pulse=True)
	check("pulse: the 0 got lost", sent, [("taster", "1"), ("taster", "0")])
	await after(5)
	gw.send_http = real
	sent.clear()
	await after(120)
	check("the 0 follows, also if the second try fails", sent, [("taster", "0")])
	sent.clear()
	await after(300)
	check("but only until it has arrived", sent, [])

	# 'reconnect' or a resend by hand while the miniserver does not answer yet
	for target, want in ((None, [("vi0", "1"), ("vi1", "7")]), ("vi0", [("vi0", "1")])):
		setup(200)
		await values(("vi0", "1"), ("vi1", "7"))
		answer["*"] = 503
		await gw._process_resend({"vi_name": target})
		await drain()
		answer["*"] = 200
		sent.clear()
		await after(200)
		check(f"resend {target or 'all'} without an answer: the values follow", sorted(sent), want)

	setup(200)
	await values(("vi0", "1"))
	answer["*"] = None
	await gw._process_resend({"vi_name": None})
	await drain()
	answer["*"] = 200
	clock[0] += 5
	gw._latest_seq[("1", "vi0")] = seq = gw._next_seq()
	gw._ms_queues["1"].put_nowait({"type": "sends", "seqs": {"vi0": seq},
	                               "sends": [("vi0", "vi0", "2", ["1"], False, False)]})
	gw.fw_flush_deferred(clock[0])
	await drain()
	await after(100)
	check("but never after a newer value", sent[-1], ("vi0", "2"))

	# Back after 30 min, but gone again for the next two requests
	setup(None)
	await values(("a", "1"), ("b", "1"), ("c", "1"))
	await after(1800)
	real, first = gw.send_http, [200, None, None]

	async def flapping(session, ms, vi, value):
		answer["*"] = first.pop(0) if first else 200
		return await real(session, ms, vi, value)
	gw.send_http = flapping
	await after(120)
	gw.send_http = real
	check("a short second outage does not cost up to 15 min", gw._guard("1").retry, {})

	# HTTP and UDP
	setup(None, use_udp=True)
	await values(("a", "1"))
	await after(60)
	answer["*"] = 200
	sent.clear()
	await after(60)
	check("with UDP: only HTTP is repeated", (sent, udp), ([("a", "1")], [("a", "1")]))
	setup(None, use_udp=True)
	await values(("a", "1"))
	await values(("a", "2"))
	answer["*"] = 200
	sent.clear()
	await after(60)
	check("with UDP: the newest value", sent, [("a", "2")])
	setup(None, use_udp=True)
	await values(("taster", "1"), pulse=True)
	check("with UDP: one reset only", udp, [("taster", "1"), ("taster", "0")])
	udp_ok = gw.send_udp_bundled
	gw.send_udp_bundled = lambda host, port, pairs: [False] * len(pairs)
	setup(None, use_udp=True)
	await values(("taster", "1"), pulse=True)
	gw.send_udp_bundled = udp_ok
	answer["*"] = 200
	sent.clear()
	await after(60)
	check("UDP failed too: the 0 follows, the 1 may have arrived by HTTP", sent, [("taster", "0")])

	# Codes that count for the firewall are not touched
	for status in (400, 401, 403, 404, 429):
		setup(200)
		await values(("a", "0"))
		answer["*"] = status
		await values(("a", "1"))
		check(f"{status} is not repeated by the retry", gw._guard("1").retry, {})

	for status in (401, 403, 404, 429):
		setup(200)
		await values(*[(vi, "0") for vi, _ in many])
		answer["*"] = None
		await values(*many)
		answer["*"] = status
		sent.clear()
		await after(50)
		limit = {401: 1, 403: 5, 404: 5, 429: 5}[status]
		check(f"no answer, then {status}: at most {limit} request(s) in 50 s", len(sent) <= limit, True)

	setup(None)
	await values(("a", "1"), ("b", "1"))
	answer["*"] = 401
	await after(5)
	answer["*"] = 200
	sent.clear()
	await after(70)
	check("no answer, then 401, then back: all values arrive once", sorted(sent), [("a", "1"), ("b", "1")])

	setup(None)
	await values(("a", "1"), ("b", "1"))
	await after(100)
	answer["*"] = 200
	sent.clear()
	gw.login_config_changed(gw._miniservers, {"1": dict(gw._miniservers["1"], fulluri="http://new")})
	await after(2)
	check("new address: tried at once", len(sent), 2)

	setup(None)
	await values(("a", "1"), ("b", "1"))
	gw.fw_prune({"a"})
	answer["*"] = 200
	sent.clear()
	await after(120)
	check("an input that is no longer subscribed is dropped", sent, [("a", "1")])


asyncio.run(main())
print("FAILED" if failures else "All tests passed", failures or "")
sys.exit(1 if failures else 0)
