import importlib.util
import json
from pathlib import Path
import sys
import unittest
from unittest import mock

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location(
    "issue_device_certificate", Path(__file__).with_name("issue-device-certificate.py"))
script = importlib.util.module_from_spec(spec)
spec.loader.exec_module(script)


class ArgumentTests(unittest.TestCase):
    def test_invalid_combinations_are_rejected(self):
        for argv in (
            ["--csr", __file__, "--cn", "a.example"],
            ["--csr", __file__, "--pkcs12"],
            ["--yes"],
            ["--san", "a.example"],
            ["--cn", "Core Switch"],
            ["--cn", "a.example", "--pkcs12-legacy"],
            ["--cn", "a.example", "--validity", "2y"],
        ):
            with self.subTest(argv=argv), mock.patch("sys.stderr"), self.assertRaises(SystemExit):
                script.parse_args(argv)


class ExpiryWarningTests(unittest.TestCase):
    def warning(self, leaf, intermediate):
        chain = [{"validity": {"end": f"{day}T00:00:00Z"}} for day in (leaf, intermediate)]
        with mock.patch.object(script, "run", return_value=json.dumps(chain).encode()):
            return script.expiry_warning(Path("device.crt"))

    def test_warns_only_when_leaf_outlives_intermediate(self):
        self.assertIn("2031-12-29", self.warning("2032-01-01", "2031-12-29"))
        self.assertEqual(self.warning("2031-12-29", "2031-12-29"), "")


class PasswordPromptTests(unittest.TestCase):
    def test_mismatch_and_empty_password_are_rejected(self):
        for answers in (["one", "two"], [""]):
            with self.subTest(answers=answers), \
                    mock.patch.object(script.getpass, "getpass", side_effect=answers), \
                    self.assertRaises(ValueError):
                script.prompt_pkcs12_password()


if __name__ == "__main__":
    unittest.main()
