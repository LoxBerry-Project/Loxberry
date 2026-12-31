#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
test_gateway_udp_failed.py - offline test: MQTT Gateway V2 does not treat a
value as delivered if its UDP packet could not even leave the LoxBerry (e.g.
"Network is unreachable").

Runs the real send worker functions with a fake socket and a fake send_http().
Needs neither broker nor Miniserver nor aiomqtt/aiohttp.

Usage: python3 libs/pythonlib/testing/test_gateway_udp_failed.py [path/to/mqtt_gateway.py]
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
broken = lambda packet: False    # packet -> True: sendto() fails
packets = []                     # every packet that left
http = []                        # (vi, value) of every HTTP request
http_ok = [True]


def check(name, got, expected):
	global failures
	if got == expected:
		print(f"ok   {name}")
	else:
		failures += 1
		print(f"FAIL {name}: expected {expected!r}, got {got!r}")


class FakeSocket:
	def sendto(self, data, addr):
		packet = data.decode("utf-8")
		if broken(packet):
			raise OSError(101, "Network is unreachable")
		packets.append(packet)

	def close(self):
		pass


class SocketModule:
	"""socket module for the gateway, only socket() is replaced"""
	real = gw.socket

	def __getattr__(self, name):
		return getattr(SocketModule.real, name)

	def socket(self, *args):
		return FakeSocket()


async def fake_send_http(session, ms, vi, value):
	http.append((vi, value))
	return (True, 200) if http_ok[0] else (False, None)


gw.socket = SocketModule()
gw.send_http = fake_send_http
gw.ms_mem_tick = lambda *a, **k: None


def setup(use_http=False):
	global broken
	broken = lambda packet: False
	http_ok[0] = True
	gw._fw_reset_state()
	gw._cache.clear()
	gw._latest_seq.clear()
	gw._ms_queues.clear()
	gw._ms_queues["1"] = asyncio.Queue()
	gw._udp_out_sock = None
	gw._use_http, gw._use_udp = use_http, True
	gw._reset_delay_ms = 0
	gw._stat_failed = gw._sent_since_summary = 0
	gw._miniservers = {"1": {"fulluri": "http://ms", "ipaddress": "127.0.0.1", "use_https": False}}
	packets.clear()
	http.clear()


async def values(*pairs, pulse=False, force=False):
	q = gw._ms_queues["1"]
	ev = asyncio.Event()
	q.put_nowait({"type": "sends", "force": force, "received_at": 0.0, "received_ts": "",
	              "sends": [(vi, vi, value, ["1"], pulse, pulse) for vi, value in pairs]})
	for _ in range(3):
		while not q.empty():
			job = q.get_nowait()
			if job["type"] == "reset":
				await gw._process_reset(None, "1", job, ev)
			else:
				await gw._process_sends(None, "1", q, job, ev)
		for _ in range(5):
			await asyncio.sleep(0)   # delayed reset jobs


def sent():
	"""All name=value pairs that left"""
	return [pair for p in packets for pair in p.split(": ", 1)[1].split()]


def per_ms(vi):
	return gw._cache[vi]["per_ms"]["1"]


async def main():
	global broken

	setup()
	await values(("power", "2"))
	await values(("power", "2"))
	check("an unchanged value is sent once", sent(), ["power=2"])
	check("the WebUI shows sent_ok", per_ms("power")["udp"]["status"], "sent_ok")

	broken = lambda packet: True
	await values(("power", "0"))
	check("network gone: nothing sent", sent(), ["power=2"])
	check("network gone: the WebUI shows send_failed", per_ms("power")["udp"]["status"], "send_failed")
	check("network gone: counted as failed, not as sent", (gw._stat_failed, gw._sent_since_summary), (1, 1))
	broken = lambda packet: False
	await values(("power", "0"))
	check("network back: the same value is sent with the next message", sent(), ["power=2", "power=0"])
	check("network back: the WebUI shows sent_ok", per_ms("power")["udp"]["status"], "sent_ok")
	await values(("power", "0"))
	check("and then not again", sent(), ["power=2", "power=0"])

	# 30 values need several packets, only the one with vi7 fails.
	setup()
	many = [(f"virtualinput_{i:02}", "1") for i in range(30)]
	broken = lambda packet: "virtualinput_07=" in packet
	await values(*many)
	lost = [vi for vi, _ in many if per_ms(vi)["udp"]["status"] == "send_failed"]
	check("one of several packets fails: only its values are lost",
	      sorted(lost + [p.split("=")[0] for p in sent()]), sorted(vi for vi, _ in many))
	check("the failed packet had more than one value, but not all", 1 < len(lost) < 30, True)
	broken = lambda packet: False
	packets.clear()
	await values(*many)
	check("only the lost values are sent again", sent(), [f"{vi}=1" for vi in lost])

	setup()
	await values(("button", "1"), pulse=True)
	check("pulse with reset", sent(), ["button=1", "button=0"])
	setup()
	broken = lambda packet: True
	await values(("button", "1"), pulse=True)
	broken = lambda packet: False
	await values()
	check("no reset for a pulse that was not sent", sent(), [])
	setup()
	broken = lambda packet: "=0" in packet
	await values(("button", "1"), pulse=True)
	check("reset fails: the WebUI shows send_failed", per_ms("button")["udp"]["status"], "send_failed")
	check("reset fails: the 0 is not remembered", per_ms("button")["value"], None)

	# HTTP and UDP: one of them is enough, as before.
	setup(use_http=True)
	broken = lambda packet: True
	await values(("power", "1"))
	await values(("power", "1"))
	check("HTTP ok, UDP fails: delivered", http, [("power", "1")])
	check("HTTP ok, UDP fails: both results are shown",
	      (per_ms("power")["http"]["status"], per_ms("power")["udp"]["status"]), ("sent_ok", "send_failed"))
	setup(use_http=True)
	broken = lambda packet: True
	await values(("button", "1"), pulse=True)
	check("HTTP ok, UDP fails: one reset", http, [("button", "1"), ("button", "0")])
	setup(use_http=True)
	await values(("button", "1"), pulse=True)
	check("HTTP and UDP ok: one reset each", (http, sent()),
	      ([("button", "1"), ("button", "0")], ["button=1", "button=0"]))
	setup(use_http=True)
	http_ok[0] = False
	broken = lambda packet: True
	await values(("power", "1"))
	http_ok[0] = True
	broken = lambda packet: False
	await values(("power", "1"))
	check("both fail: sent again with the next message", (http, sent()), ([("power", "1")] * 2, ["power=1"]))

	setup()
	await values(("a", "1"), ("a", "1"))
	check("a value twice in one job is sent once", sent(), ["a=1"])
	setup()
	failed = []
	broken = lambda packet: not failed and not failed.append(1)
	await values(("a" * 150, "1"), ("a" * 150, "2"))
	check("first packet fails, the second has the newer value", per_ms("a" * 150)["value"], "2")

	setup()
	broken = lambda packet: True
	await values(("power", "1"), force=True)
	check("resend by hand fails: shown", per_ms("power")["udp"]["status"], "send_failed")

	check("no address: nothing counts as sent", gw.send_udp_bundled("", 7777, [("a", "1"), ("b", "1")]), [False, False])
	check("nothing to send", gw.send_udp_bundled("127.0.0.1", 7777, []), [])


asyncio.run(main())
print("FAILED" if failures else "All tests passed", failures or "")
sys.exit(1 if failures else 0)
