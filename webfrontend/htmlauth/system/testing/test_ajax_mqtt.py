import json
from pathlib import Path
import subprocess
import tempfile
import unittest


ENDPOINT = Path(__file__).resolve().parents[1] / "ajax/ajax-mqtt.php"
DRIVER = r"""
set_error_handler(function($severity, $message, $file, $line) {
    if (!(error_reporting() & $severity)) return false;  // silenced with @
    throw new ErrorException($message, 0, $severity, $file, $line);
});
$_SERVER['HTTP_HOST'] = 'localhost';
$_GET = json_decode($argv[1], true);
$_POST = json_decode($argv[2], true);
// php://input is empty on the command line
class FakeInput {
    public $context;
    private $pos = 0;
    function stream_open($path, $mode, $options, &$opened) { return $path === 'php://input'; }
    function stream_read($count) { $part = substr($GLOBALS['argv'][4], $this->pos, $count); $this->pos += strlen($part); return $part; }
    function stream_eof() { return $this->pos >= strlen($GLOBALS['argv'][4]); }
    function stream_stat() { return array(); }
}
register_shutdown_function(function() { fwrite(STDERR, "HTTP " . (http_response_code() ?: 200)); });
if ($argv[4] !== '') {
    stream_wrapper_unregister('php');
    stream_wrapper_register('php', 'FakeInput');
}
require $argv[3];
"""


class AjaxMqttTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        (self.home / "loxberry_system.php").write_text(
            "<?php define('LBSCONFIGDIR', " + json.dumps(str(self.home)) + ");"
        )
        (self.home / "mqttgateway.json").write_text(
            json.dumps({"subscriptions_v2": [{"topic": "test/v2"}]})
        )
        (self.home / "subscriptions.json").write_text(
            json.dumps({"Subscriptions": [{"topic": "test/current"}]})
        )

    def request(self, get=None, post=None, body="", status=200):
        result = subprocess.run(
            ["php", "-d", "include_path=" + str(self.home), "-r", DRIVER,
             json.dumps(get or {}), json.dumps(post or {}), str(ENDPOINT), body],
            capture_output=True, text=True,
        )
        result.stderr, _, code = result.stderr.rpartition("HTTP ")
        self.assertEqual(code, str(status), result.stderr)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("Undefined", result.stderr)
        return result

    def test_subscription_get_and_post_dispatch(self):
        for action, key, topic in (
            ("get_subscriptions", "Subscriptions", "test/current"),
            ("get_subscriptions_v2", "subscriptions_v2", "test/v2"),
        ):
            for method in ("get", "post"):
                with self.subTest(action=action, method=method):
                    result = self.request(**{method: {"ajax": action}})
                    self.assertEqual(json.loads(result.stdout)[key][0]["topic"], topic)
                    self.assertEqual(result.stderr, "")

    def test_subscription_save_dispatch_validates_body(self):
        for action, key in (
            ("save_subscriptions", "Subscriptions"),
            ("save_subscriptions_v2", "subscriptions_v2"),
        ):
            for method in ("get", "post"):
                with self.subTest(action=action, method=method):
                    result = self.request(status=400, **{method: {"ajax": action}})
                    self.assertEqual(json.loads(result.stdout), {"error": "Missing " + key + " data"})
                    self.assertEqual(result.stderr, "")

    def test_later_action_does_not_access_missing_indexes(self):
        for method in ("get", "post"):
            result = self.request(**{method: {"ajax": "mqtt_external_ca_status"}})
            self.assertEqual(json.loads(result.stdout), {"exists": False})
            self.assertEqual(result.stderr, "")

    def test_post_takes_precedence(self):
        result = self.request(
            get={"ajax": "get_subscriptions_v2"},
            post={"ajax": "get_subscriptions"},
        )
        self.assertIn("Subscriptions", json.loads(result.stdout))

    def test_missing_action_is_reported_without_notice(self):
        result = self.request(status=500)
        self.assertIn("ajax not set", result.stderr)
        self.assertEqual(result.stdout, "")

    def test_cli_without_argument_is_reported_without_notice(self):
        result = subprocess.run(
            ["php", "-d", "include_path=" + str(self.home), str(ENDPOINT)],
            capture_output=True, text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ajax not set", result.stderr)
        self.assertNotIn("Undefined", result.stderr)

    def test_no_list_yet_is_an_empty_list(self):
        for content in (None, "", "\n", "{}", '{"Subscriptions": []}'):
            with self.subTest(content=content):
                (self.home / "subscriptions.json").unlink()
                if content is not None:
                    (self.home / "subscriptions.json").write_text(content)
                result = self.request(get={"ajax": "get_subscriptions"})
                self.assertEqual(json.loads(result.stdout), {"Subscriptions": []})
                (self.home / "subscriptions.json").touch()

    def test_damaged_list_is_an_error_not_an_empty_list(self):
        for content in ('{"Subscriptions": [{"Id": "a/b"', "null", "x"):
            with self.subTest(content=content):
                (self.home / "subscriptions.json").write_text(content)
                result = self.request(get={"ajax": "get_subscriptions"}, status=500)
                self.assertNotIn("Subscriptions", json.loads(result.stdout))
                self.assertIn("Could not read", result.stderr)

    def save(self, subscriptions, **kwargs):
        return self.request(get={"ajax": "save_subscriptions"},
                            body=json.dumps({"Subscriptions": subscriptions}), **kwargs)

    def test_save_replaces_the_list(self):
        listfile = self.home / "subscriptions.json"
        listfile.chmod(0o640)
        before = sorted(p.name for p in self.home.iterdir())
        result = self.save([{"Id": "haus/tür"}, {"Id": "b"}])
        self.assertEqual(json.loads(result.stdout), {"status": "ok", "count": 2})
        self.assertEqual(json.loads(listfile.read_text(encoding="utf-8")),
                         {"Subscriptions": [{"Id": "haus/tür"}, {"Id": "b"}]})
        self.assertEqual(listfile.stat().st_mode & 0o777, 0o640)
        self.assertEqual(sorted(p.name for p in self.home.iterdir()), before)

    def test_save_keeps_a_link(self):
        listfile, target = self.home / "subscriptions.json", self.home / "elsewhere.json"
        listfile.rename(target)
        listfile.symlink_to(target)
        self.save([{"Id": "new"}])
        self.assertTrue(listfile.is_symlink())
        self.assertEqual(json.loads(target.read_text())["Subscriptions"], [{"Id": "new"}])

    def test_save_without_a_list_changes_nothing(self):
        before = (self.home / "subscriptions.json").read_text()
        for value in (None, "x", 1):
            with self.subTest(value=value):
                self.save(value, status=400)
                self.assertEqual((self.home / "subscriptions.json").read_text(), before)

    def test_failed_write_keeps_the_old_list(self):
        # A limit for the file size stands in for the full disk
        listfile = self.home / "subscriptions.json"
        before = listfile.read_text()
        many = [{"Id": "topic/%d" % i} for i in range(20000)]
        body = self.home / "body.json"
        body.write_text(json.dumps({"Subscriptions": many}))
        names = sorted(p.name for p in self.home.iterdir())
        driver = DRIVER.replace("$GLOBALS['argv'][4]", "$GLOBALS['body']").replace(
            "if ($argv[4] !== '')", "$GLOBALS['body'] = file_get_contents($argv[4]);\nif (true)")
        result = subprocess.run(
            ["bash", "-c", 'trap "" XFSZ; ulimit -f 100; exec php -d "include_path=$0" -r "$@"', str(self.home),
             driver, json.dumps({"ajax": "save_subscriptions"}), "{}", str(ENDPOINT), str(body)],
            capture_output=True, text=True,
        )
        self.assertTrue(result.stderr.endswith("HTTP 500"), result.stderr[-300:])
        self.assertEqual(listfile.read_text(), before)
        self.assertEqual(sorted(p.name for p in self.home.iterdir()), names)


if __name__ == "__main__":
    unittest.main()
