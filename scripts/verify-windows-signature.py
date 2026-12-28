"""The published Windows Setup's update signature, checked with openssl alone. Usage: verify-windows-signature.py <Setup.exe> <sig> <version>"""
import base64, hashlib, importlib.util, os, re, subprocess, sys, tempfile
root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
spec = importlib.util.spec_from_file_location("v", os.path.join(root, "scripts/verify-release.py")); v = importlib.util.module_from_spec(spec); spec.loader.exec_module(v)
exe, sig, version = sys.argv[1:4]
src = open(os.path.join(root, "Sources/PulseCore/NewVersion.swift"), encoding="utf-8").read()
key = max(re.findall(r'"([A-Za-z0-9+/=]{60,})"', src[src.index("makersKey"):][:600]), key=len)
raw = base64.b64decode(key)
if len(raw) == 65: raw = raw[1:]
der = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d030107034200") + b"\x04" + raw if len(raw) == 64 else raw
data = open(exe, "rb").read(); digest = hashlib.sha256(data).hexdigest(); good = True
with tempfile.TemporaryDirectory() as w:
    open(w + "/key.pem", "w").write("-----BEGIN PUBLIC KEY-----\n" + base64.encodebytes(der).decode() + "-----END PUBLIC KEY-----\n")
    open(w + "/s", "wb").write(v.der_signature(base64.b64decode(open(sig).read().strip())))
    for system, ver, holds in ((("windows", version, True)), ("windows", "9.9.9", False), ("mac", version, False)):
        open(w + "/m", "wb").write(f"Steinra update\n{system}\n{ver}\n{len(data)}\n{digest}\n".encode())
        r = subprocess.run(["openssl", "dgst", "-sha256", "-verify", w + "/key.pem", "-signature", w + "/s", w + "/m"], capture_output=True, text=True)
        ok = (r.returncode == 0) == holds; good &= ok
        print("ok  " if ok else "BAD ", system, ver, "holds" if r.returncode == 0 else "does not hold", r.stderr.strip()[:100] if not ok else "")
sys.exit(0 if good else 1)
