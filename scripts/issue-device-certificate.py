#!/usr/bin/env python3
"""Issue a network-device certificate using the step-ca JWK provisioner."""

import argparse
import base64
import binascii
from datetime import datetime
import getpass
import ipaddress
import json
import os
from pathlib import Path
import platform
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from typing import List


ROOT = Path(__file__).resolve().parent.parent
CA_URL = "https://ca.k3s.mydome.ro"
PROVISIONER = "network-devices"
TRUSTED_ROOT = ROOT / "k3s-manifests/infrastructure/controllers/cert-manager/pki/mydome-root-ca.crt"
KEY_TYPES = {
    "rsa2048": ("--kty", "RSA", "--size", "2048"),
    "rsa3072": ("--kty", "RSA", "--size", "3072"),
    "rsa4096": ("--kty", "RSA", "--size", "4096"),
    "ec-p256": ("--kty", "EC", "--curve", "P-256"),
    "ec-p384": ("--kty", "EC", "--curve", "P-384"),
}


def install_command(*args: str) -> None:
    print("+ " + " ".join(args), flush=True)
    result = subprocess.run(args)
    if result.returncode:
        raise RuntimeError(f"{args[0]} failed with exit {result.returncode}.")


def ensure_tools() -> None:
    missing = [tool for tool in ("kubectl", "step") if not shutil.which(tool)]
    if not missing:
        return
    system = platform.system()
    if system == "Darwin":
        manager = "brew"
        description = "Homebrew"
    elif system == "Linux" and Path("/etc/os-release").exists():
        release = Path("/etc/os-release").read_text(encoding="utf-8")
        if not re.search(r'^ID="?ubuntu"?$', release, re.MULTILINE):
            raise RuntimeError("Automatic installation is supported only on Ubuntu Linux.")
        manager = "apt-get"
        description = "apt (including third-party package repositories and sudo)"
    else:
        raise RuntimeError(f"Automatic prerequisite installation is not supported on {system}.")
    if not shutil.which(manager):
        raise RuntimeError(f"Install {manager} first, then rerun the script.")
    print(f"Missing: {', '.join(missing)}. Installation uses {description}.")
    if input("Install missing prerequisites? [y/N]: ").strip().lower() not in ("y", "yes"):
        raise RuntimeError("Prerequisite installation declined.")
    if system == "Darwin":
        packages = {"kubectl": "kubernetes-cli", "step": "step"}
        install_command("brew", "install", *(packages[tool] for tool in missing))
    else:
        install_ubuntu_tools(missing)
    missing = [tool for tool in missing if not shutil.which(tool)]
    if missing:
        raise RuntimeError(f"Installed commands are not on PATH: {', '.join(missing)}. "
                           "Restart the terminal and retry.")


def install_ubuntu_tools(missing: List[str]) -> None:
    sudo = () if os.geteuid() == 0 else ("sudo",)
    if sudo and not shutil.which("sudo"):
        raise RuntimeError("sudo is required to install Ubuntu prerequisites.")
    install_command(*sudo, "apt-get", "update")
    install_command(*sudo, "apt-get", "install", "-y", "curl", "ca-certificates")
    repos = {
        "step": ("https://packages.smallstep.com/keys/apt/repo-signing-key.gpg",
                 "https://packages.smallstep.com/stable/debian", "debs main"),
        "kubectl": ("https://pkgs.k8s.io/core:/stable:/v1.37/deb/Release.key",
                    "https://pkgs.k8s.io/core:/stable:/v1.37/deb/", "/"),
    }
    with tempfile.TemporaryDirectory(prefix="device-cert-install-") as directory:
        for tool in missing:
            key_url, source_url, suite = repos[tool]
            key = Path(directory) / f"{tool}.asc"
            source = Path(directory) / f"{tool}.list"
            key_destination = f"/etc/apt/keyrings/device-cert-{tool}.asc"
            source_destination = f"/etc/apt/sources.list.d/device-cert-{tool}.list"
            install_command("curl", "-fsSL", key_url, "-o", str(key))
            source.write_text(f"deb [signed-by={key_destination}] {source_url} {suite}\n", encoding="utf-8")
            install_command(*sudo, "install", "-d", "-m", "755", "/etc/apt/keyrings")
            for new, destination in ((key, key_destination), (source, source_destination)):
                existing = Path(destination)
                if existing.exists():
                    if not existing.is_file() or existing.read_bytes() != new.read_bytes():
                        raise RuntimeError(f"Repository file {destination} differs; resolve it before retrying.")
                else:
                    install_command(*sudo, "install", "-m", "644", str(new), destination)
        install_command(*sudo, "apt-get", "update")
        packages = {"kubectl": "kubectl", "step": "step-cli"}
        install_command(*sudo, "apt-get", "install", "-y", *(packages[tool] for tool in missing))


def run(*args: str) -> bytes:
    result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode:
        detail = result.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"{args[0]} failed: {detail or f'exit {result.returncode}'}")
    return result.stdout


def name(value: str) -> str:
    value = value.strip()
    if not value or "%" in value:
        raise ValueError("Enter a DNS name or IP address.")
    try:
        return str(ipaddress.ip_address(value))
    except ValueError:
        if re.fullmatch(r"[0-9.]+", value):
            raise ValueError("Invalid IP address.") from None
    value = value.lower()
    labels = value.split(".")
    if labels[0] == "*":
        labels = labels[1:]
    if (
        len(value) > 253
        or not labels
        or any(not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label) for label in labels)
    ):
        raise ValueError("Enter a valid DNS name or IP address.")
    return value


def duration(value: str) -> str:
    value = value.strip().lower() or "1y"
    match = re.fullmatch(r"([0-9]{1,6})([ymdh])", value)
    if not match:
        raise ValueError("Use a whole number followed by y, d, h or m, such as 1y or 30d.")
    amount, unit = match.groups()
    minutes = int(amount) * {"y": 365 * 24 * 60, "d": 24 * 60, "h": 60, "m": 1}[unit]
    if not 5 <= minutes <= 365 * 24 * 60:
        raise ValueError("Validity must be between 5m and 1y (365 days).")
    return f"{minutes // 60}h" if minutes % 60 == 0 else f"{minutes}m"


def common_name_value(value: str) -> str:
    value = value.strip()
    if not value or not value.isprintable() or len(value.encode("utf-8")) > 64:
        raise ValueError("Enter a printable common name of at most 64 bytes.")
    return value


def key_type_value(value: str) -> str:
    value = value.strip().lower() or "rsa2048"
    if value not in KEY_TYPES:
        raise ValueError(f"Choose one of: {', '.join(KEY_TYPES)}.")
    return value


def default_sans(common_name: str) -> List[str]:
    try:
        return [name(common_name)]
    except ValueError:
        return []


def prompt(message: str, convert):
    while True:
        try:
            return convert(input(message))
        except ValueError as exc:
            print(exc, file=sys.stderr)


def prompt_sans(sans: List[str]) -> List[str]:
    while True:
        value = input("SAN (DNS or IP; blank to finish): ").strip()
        if not value:
            if sans:
                return sans
            print("Enter at least one DNS or IP SAN.", file=sys.stderr)
            continue
        try:
            san = name(value)
        except ValueError as exc:
            print(exc, file=sys.stderr)
            continue
        if san not in sans:
            sans.append(san)


def confirmed(question: str) -> bool:
    return input(f"{question} [y/N]: ").strip().lower() in ("y", "yes")


def prompt_pkcs12_password() -> str:
    password = getpass.getpass("PKCS#12 export password: ")
    if not password or password != password.rstrip():
        raise ValueError("The password must not be empty or end with a space.")
    if getpass.getpass("Repeat the export password: ") != password:
        raise ValueError("The passwords do not match.")
    return password


def argument(convert):
    def parse(value: str):
        try:
            return convert(value)
        except ValueError as exc:
            raise argparse.ArgumentTypeError(str(exc)) from None
    return parse


def existing_file(value: str) -> Path:
    path = Path(value).expanduser()
    if not path.is_file():
        raise ValueError(f"File not found: {path}")
    return path


def parse_args(argv: List[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="issue-device-certificate.sh",
        description="Issue a network-device certificate from the MyDOME step-ca. "
                    "Without --cn or --csr the script asks for the details.",
        epilog="See scripts/README.md for examples.",
        allow_abbrev=False,
    )
    parser.add_argument("--cn", type=argument(common_name_value), help="common name")
    parser.add_argument("--san", action="append", default=[], type=argument(name),
                        help="DNS name or IP address; repeat for more (needs --cn)")
    parser.add_argument("--validity", type=argument(duration), help="5m to 1y (default: 1y)")
    parser.add_argument("--key-type", choices=list(KEY_TYPES), help="default: rsa2048")
    parser.add_argument("--csr", type=argument(existing_file),
                        help="sign a CSR created on the device; no private key is generated")
    parser.add_argument("--yes", action="store_true", help="sign the --csr without asking")
    parser.add_argument("--out", help="output directory (default: ./certificates_tmp)")
    parser.add_argument("--pkcs12", action="store_true", help="also write device.p12")
    parser.add_argument("--pkcs12-password-file", type=argument(existing_file),
                        help="read the export password from a file instead of asking")
    parser.add_argument("--pkcs12-legacy", action="store_true",
                        help="use old PKCS#12 algorithms for devices that need them")
    parser.add_argument("--kubeconfig", help="default: $K3S_KUBECONFIG or k3s.yaml in the repository")
    parser.add_argument("--trusted-root", type=Path, default=TRUSTED_ROOT,
                        help="root CA certificate to trust (default: the copy in k3s-manifests)")
    args = parser.parse_args(argv)

    if args.csr:
        for option in ("cn", "san", "key_type", "pkcs12"):
            if getattr(args, option):
                parser.error(f"--{option.replace('_', '-')} cannot be used with --csr")
    elif args.yes:
        parser.error("--yes needs --csr")
    if args.san and not args.cn:
        parser.error("--san needs --cn")
    if (args.pkcs12_password_file or args.pkcs12_legacy) and not args.pkcs12:
        parser.error("--pkcs12-password-file and --pkcs12-legacy need --pkcs12")
    if args.cn and not (args.san or default_sans(args.cn)):
        parser.error("--cn is not a DNS name or IP address; add at least one --san")
    return args


def expiry_warning(certificate: Path) -> str:
    chain = json.loads(run("step", "certificate", "inspect", str(certificate), "--bundle", "--format", "json"))
    ends = [datetime.strptime(item["validity"]["end"], "%Y-%m-%dT%H:%M:%SZ") for item in chain]
    if len(ends) < 2 or ends[0] <= min(ends[1:]):
        return ""
    return (f"WARNING: the certificate expires on {ends[0]:%Y-%m-%d}, after the intermediate CA "
            f"({min(ends[1:]):%Y-%m-%d}). Devices will reject it from the earlier date.")


def main() -> None:
    args = parse_args(sys.argv[1:])
    ensure_tools()
    os.umask(0o077)

    trusted_root = args.trusted_root.expanduser()
    if not trusted_root.is_file():
        raise RuntimeError(f"Trusted root certificate not found: {trusted_root}")
    kubeconfig = Path(args.kubeconfig or os.environ.get("K3S_KUBECONFIG") or ROOT / "k3s.yaml").expanduser()
    if not kubeconfig.is_file():
        raise RuntimeError(f"Kubeconfig not found: {kubeconfig}")
    context = run("kubectl", "--kubeconfig", str(kubeconfig), "config", "current-context").decode().strip()
    if not context:
        raise RuntimeError("The kubeconfig has no current context.")
    kubectl = ("kubectl", "--kubeconfig", str(kubeconfig), "--context", context, "-n", "step-ca")
    print(f"Kubeconfig: {kubeconfig}\nKubernetes context: {context}")

    fingerprint = run("step", "certificate", "fingerprint", str(trusted_root)).decode().strip()
    try:
        run("step", "ca", "health", "--ca-url", CA_URL, "--root", str(trusted_root))
    except RuntimeError as exc:
        raise RuntimeError(f"Cannot reach a CA trusted by {trusted_root} at {CA_URL}. {exc}") from None
    run(*kubectl, "get", "secret", "step-ca-device-provisioner-password", "-o", "name")
    print(f"CA {CA_URL} is healthy; trusted root SHA-256 {fingerprint}")

    interactive = not (args.cn or args.csr)
    common_name, sans, key_type = args.cn, [], args.key_type or "rsa2048"
    validity, location, pkcs12 = args.validity, args.out, args.pkcs12
    csr_data = b""
    if args.csr:
        csr_data = args.csr.read_bytes()
        with tempfile.TemporaryDirectory(prefix="device-csr-") as directory:
            copy = Path(directory) / "device.csr"
            copy.write_bytes(csr_data)
            print(run("step", "certificate", "inspect", str(copy)).decode())
        if not args.yes and not confirmed("Sign this request with the names shown above?"):
            raise RuntimeError("The CSR was not confirmed; no certificate was issued.")
    else:
        if interactive:
            common_name = prompt("Common name: ", common_name_value)
        sans = default_sans(common_name)
        sans += [san for san in dict.fromkeys(args.san) if san not in sans]
        if interactive:
            sans = prompt_sans(sans)
    if interactive:
        validity = validity or prompt("Validity [1y]: ", duration)
        if not args.key_type:
            key_type = prompt(f"Key type ({', '.join(KEY_TYPES)}) [rsa2048]: ", key_type_value)
        pkcs12 = pkcs12 or confirmed("Also create a PKCS#12 file (device.p12)?")
    validity = validity or duration("1y")
    pkcs12_password = prompt_pkcs12_password() if pkcs12 and not args.pkcs12_password_file else ""
    if not args.csr:
        print(f"Common name: {common_name}\nSANs: {', '.join(sans)}\nKey type: {key_type}")
    print(f"Validity: {validity}")

    if interactive and not location:
        location = input("Certificate output directory [./certificates_tmp]: ").strip()
    temp_root = Path(os.path.abspath(os.path.expanduser(location or "./certificates_tmp")))
    if location:
        print("Custom locations may not be Git-ignored or encrypted; protect private files.")
    temp_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = temp_root.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
        raise RuntimeError(f"{temp_root} must be an owner-only directory owned by the current user.")
    output = Path(tempfile.mkdtemp(prefix="device-certificate-", dir=temp_root))
    password_path = output / ".provisioner-password"
    pkcs12_password_path = output / ".pkcs12-password"
    signing_started = False
    try:
        root_cert = output / "root-ca.crt"
        root_cert.write_bytes(trusted_root.read_bytes())

        secret = json.loads(run(*kubectl, "get", "secret", "step-ca-device-provisioner-password", "-o", "json"))
        password = base64.b64decode(secret["data"]["password"], validate=True)
        del secret
        if not password:
            raise ValueError("The provisioner password Secret is empty.")
        password_path.write_bytes(password)
        del password

        csr = output / "device.csr"
        key = output / "device.key"
        cert = output / "device.crt"
        if args.csr:
            csr.write_bytes(csr_data)
        else:
            san_args = tuple(arg for item in sans for arg in ("--san", item))
            run("step", "certificate", "create", common_name, str(csr), str(key), "--csr",
                "--no-password", "--insecure", *KEY_TYPES[key_type], *san_args)
        signing_started = True
        run("step", "ca", "sign", str(csr), str(cert), "--provisioner", PROVISIONER,
            "--provisioner-password-file", str(password_path), "--ca-url", CA_URL,
            "--root", str(root_cert), "--not-after", validity)
        run("step", "certificate", "verify", str(cert), "--roots", str(root_cert))
        files = ["device.csr", "device.crt (leaf and intermediate)", "root-ca.crt"]
        if not args.csr:
            files.insert(0, "device.key (private)")
        if pkcs12:
            password_file = args.pkcs12_password_file
            if not password_file:
                pkcs12_password_path.write_text(pkcs12_password, encoding="utf-8")
                password_file = pkcs12_password_path
            legacy = ("--legacy",) if args.pkcs12_legacy else ()
            run("step", "certificate", "p12", str(output / "device.p12"), str(cert), str(key),
                "--ca", str(root_cert), "--password-file", str(password_file), *legacy)
            files.append("device.p12 (private, password protected)")
        details = run("step", "certificate", "inspect", str(cert), "--short").decode()
        listing = "".join(f"\n  {item}" for item in files)
        print(f"\n{details}\nFiles in {output}:{listing}")
        warning = expiry_warning(cert)
        if warning:
            print(f"\n{warning}", file=sys.stderr)
    except (RuntimeError, ValueError, KeyError, OSError, binascii.Error, EOFError, KeyboardInterrupt):
        print(f"Output directory (may contain a private key): {output}", file=sys.stderr)
        if signing_started:
            print("A certificate may already have been issued; check before retrying.", file=sys.stderr)
        raise
    finally:
        password_path.unlink(missing_ok=True)
        pkcs12_password_path.unlink(missing_ok=True)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, KeyError, OSError, binascii.Error, json.JSONDecodeError, EOFError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        print("\nCancelled.", file=sys.stderr)
        sys.exit(130)
