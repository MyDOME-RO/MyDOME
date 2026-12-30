# Scripts

## issue-device-certificate

Issues a TLS certificate for a network device from the MyDOME step-ca, using the
`network-devices` provisioner.

- `issue-device-certificate.sh`: launcher. Checks for Python 3.8 or newer, then
  runs the Python script. Start with this one.
- `issue-device-certificate.py`: does the work.
- `test_issue_device_certificate.py`: unit tests
  (`python3 -m unittest discover -s scripts`).

step-ca itself is described in
[infrastructure/step-ca](../k3s-manifests/infrastructure/step-ca/README.md).

All examples run from the root of this repository.

### Requirements

- macOS or Ubuntu.
- `kubectl` and `step`. If either is missing, the script offers to install it
  with Homebrew or apt.
- step-ca deployed, and `https://ca.k3s.mydome.ro` reachable from your machine.
- A kubeconfig that can get the Secret `step-ca-device-provisioner-password` in
  the `step-ca` namespace.
- The `k3s-manifests` submodule, for the trusted root certificate.

### Kubeconfig

The script uses the first of `--kubeconfig`, `$K3S_KUBECONFIG` and `k3s.yaml` in
this repository's root, with that file's current context.

`k3s.yaml` connects to `172.16.11.110`. That address must be in the API server
certificate: `k3s_extra_tls_sans` in the Ansible inventory adds it when
`playbooks/k3s_deployment.yaml` runs. Until then `kubectl` reports a TLS error;
use a private copy that points to a control-plane node:

```sh
(
  umask 077
  mkdir -p "$HOME/.kube"
  cp k3s.yaml "$HOME/.kube/mydome.yaml"
)
cluster=$(kubectl --kubeconfig "$HOME/.kube/mydome.yaml" config view \
  -o jsonpath='{.clusters[0].name}')
kubectl --kubeconfig "$HOME/.kube/mydome.yaml" config set-cluster "$cluster" \
  --server=https://172.16.11.151:6443
export K3S_KUBECONFIG="$HOME/.kube/mydome.yaml"
```

### Modes

| Mode | Started by | What it asks |
|---|---|---|
| Interactive | neither `--cn` nor `--csr` | Every detail not given as an option |
| Flags | `--cn` | Nothing, except a PKCS#12 password if needed |
| Device CSR | `--csr` | Confirmation of the names, unless `--yes` |

Installing a missing tool always asks first.

### Options

| Option | Meaning |
|---|---|
| `--cn NAME` | Common name, at most 64 bytes. Added as a SAN if it is a DNS name or IP address. |
| `--san NAME` | Extra DNS name or IP address. Repeat for more. Needs `--cn`. |
| `--validity TIME` | A number followed by `y`, `d`, `h` or `m`, from `5m` to `1y`. Default `1y`. |
| `--key-type TYPE` | `rsa2048` (default), `rsa3072`, `rsa4096`, `ec-p256` or `ec-p384`. |
| `--csr FILE` | Sign a request made on the device. Cannot be combined with `--cn`, `--san`, `--key-type` or `--pkcs12`. |
| `--yes` | Sign the `--csr` without asking. |
| `--out DIR` | Output directory. Default `./certificates_tmp`. |
| `--pkcs12` | Also write `device.p12`. |
| `--pkcs12-password-file FILE` | Read the export password from a file. |
| `--pkcs12-legacy` | Old PKCS#12 algorithms, for devices that reject the default. |
| `--kubeconfig FILE` | See [Kubeconfig](#kubeconfig). |
| `--trusted-root FILE` | Another root certificate. Default: `mydome-root-ca.crt` in `k3s-manifests`. |
| `--help` | Show the options. |

## Examples

### Interactive

```sh
./scripts/issue-device-certificate.sh
```

A session looks like this (abridged):

```text
CA https://ca.k3s.mydome.ro is healthy; trusted root SHA-256 1970...e13d
Common name: switch1.mydome.ro
SAN (DNS or IP; blank to finish): 172.16.11.20
SAN (DNS or IP; blank to finish):
Validity [1y]:
Key type (rsa2048, rsa3072, rsa4096, ec-p256, ec-p384) [rsa2048]:
Also create a PKCS#12 file (device.p12)? [y/N]: n
Common name: switch1.mydome.ro
SANs: switch1.mydome.ro, 172.16.11.20
Key type: rsa2048
Validity: 8760h
Certificate output directory [./certificates_tmp]:
```

### A switch or access point

One name and its management address, valid for one year:

```sh
./scripts/issue-device-certificate.sh \
  --cn switch1.mydome.ro --san 172.16.11.20
```

### A device with several names

```sh
./scripts/issue-device-certificate.sh \
  --cn nas.mydome.ro \
  --san nas --san files.mydome.ro \
  --san 172.16.11.30 --san fd00::30
```

### A descriptive common name

If the common name is not a DNS name or address, give at least one `--san`.
Clients check the SANs, not the common name.

```sh
./scripts/issue-device-certificate.sh \
  --cn "Core Switch" --san core.mydome.ro
```

### A wildcard, short-lived

Quote the `*` so the shell does not expand it.

```sh
./scripts/issue-device-certificate.sh \
  --cn lab.mydome.ro --san '*.lab.mydome.ro' --validity 30d
```

### An ECDSA key

For devices that support it; smaller and faster than RSA.

```sh
./scripts/issue-device-certificate.sh \
  --cn router.mydome.ro --key-type ec-p256
```

### PKCS#12 (.p12 / .pfx)

For Windows, IPMI/iDRAC and other devices that import one file. The script asks
for the export password twice, without showing it:

```sh
./scripts/issue-device-certificate.sh --cn ipmi.mydome.ro --pkcs12
```

For an older device that cannot read the file:

```sh
./scripts/issue-device-certificate.sh \
  --cn printer.mydome.ro --pkcs12 --pkcs12-legacy
```

Without a prompt, take the password from a file and remove it afterwards:

```sh
(umask 077; openssl rand -base64 24 > "$HOME/.p12-password")
./scripts/issue-device-certificate.sh \
  --cn ipmi.mydome.ro --pkcs12 --pkcs12-password-file "$HOME/.p12-password"
# Store the password in your password manager, then:
rm "$HOME/.p12-password"
```

### A CSR created on the device (preferred)

The private key never leaves the device. Create the request in the device's web
interface or command line, including every DNS name and IP address as a SAN,
download it in PEM format, then:

```sh
./scripts/issue-device-certificate.sh --csr ~/Downloads/firewall.csr
```

The script prints the request. Check the subject and every SAN before answering
`y`: a request can ask for any name. To make a request on a Linux host:

```sh
step certificate create app.mydome.ro app.csr app.key --csr \
  --no-password --insecure --san app.mydome.ro --san 172.16.11.40

./scripts/issue-device-certificate.sh --csr app.csr --validity 90d
```

`--yes` skips the question; use it only for requests you created yourself.

### Several devices at once

```sh
while read -r name address; do
  ./scripts/issue-device-certificate.sh --cn "$name" --san "$address" \
    </dev/null || break
done <<'EOF'
switch1.mydome.ro 172.16.11.20
switch2.mydome.ro 172.16.11.21
ap1.mydome.ro 172.16.11.25
EOF
```

### Another output directory

`MyDOME` may be synced by a cloud drive, which also uploads ignored files. To
keep private keys local:

```sh
./scripts/issue-device-certificate.sh \
  --cn switch1.mydome.ro --out "$HOME/mydome-certificates"
```

The directory is created private. An existing one must be yours with no group or
other access (`chmod 700`).

## After issuing

### Output

Each run creates `device-certificate-<random>/` inside the output directory:

| File | Content |
|---|---|
| `device.key` | Private key, **not encrypted**. Not written with `--csr`. |
| `device.crt` | Device certificate followed by the intermediate CA |
| `device.csr` | Signing request |
| `root-ca.crt` | Root CA; install it on clients that must trust the device |
| `device.p12` | Only with `--pkcs12`: key, certificate and CA chain |

Check a certificate, in its output directory:

```sh
step certificate inspect device.crt --short
step certificate verify device.crt --roots root-ca.crt \
  --host switch1.mydome.ro
```

Git ignores `certificates_tmp/`, but not other directory names. Delete the key
once it is installed on the device.

### Renewal

There is no automatic renewal. Note the expiry date and run the script again
before then.

The script warns if a certificate would expire after the intermediate CA
(currently 2031-12-29). Devices reject it once the intermediate expires, so
choose a shorter `--validity`, or reissue after cert-manager renews the
intermediate.

## What the script checks

Before asking anything, it verifies that the kubeconfig can reach the password
Secret and that the CA answers with a certificate chaining to the root in
[mydome-root-ca.crt](../k3s-manifests/infrastructure/controllers/cert-manager/pki/mydome-root-ca.crt).
That file is the trust anchor, so no fingerprint needs to be compared by hand.
Its SHA-256 fingerprint is
`197048200f3d0783da96d486ee47848dc20f2245981909c586062e188407e13d`.

After signing, it verifies the new certificate against the same root.

## Problems

| Message | Fix |
|---|---|
| `Trusted root certificate not found` | `git submodule update --init k3s-manifests`, or use `--trusted-root`. |
| `Kubeconfig not found` | Use `--kubeconfig` or `K3S_KUBECONFIG`. |
| `Cannot reach a CA trusted by ...` | Check DNS for `ca.k3s.mydome.ro` and that step-ca runs. A certificate error means the CA does not chain to the trusted root: do not work around it. |
| `kubectl failed: ... certificate is valid for ...` | See [Kubeconfig](#kubeconfig). |
| `kubectl failed: ... NotFound` | step-ca is not deployed in that cluster. |
| `must be an owner-only directory` | `chmod 700` the output directory, or choose another. |

A run that fails after it starts signing keeps its output directory, which may
contain a private key. Delete it if you do not need it.
