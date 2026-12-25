import sys, os, base64, json, datetime, subprocess
from cryptography import x509
from cryptography.x509.oid import NameOID, ExtendedKeyUsageOID
from cryptography.hazmat.primitives import hashes, serialization as S
from cryptography.hazmat.primitives.asymmetric import rsa, ec, utils
st = os.environ["STATE"]; now = datetime.datetime.now(datetime.timezone.utc); day = datetime.timedelta(days=1)
def name(cn, **k): return x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)] + [x509.NameAttribute(getattr(NameOID, a), v) for a, v in k.items()])
def save(p, d): open(p, "wb").write(d)
def pem(k): return k.private_bytes(S.Encoding.PEM, S.PrivateFormat.PKCS8, S.NoEncryption())
def load(p): return S.load_pem_private_key(open(p, "rb").read(), None)
def cert(subject, issuer, pub, key, days, ca):
    b = x509.CertificateBuilder().subject_name(subject).issuer_name(issuer).public_key(pub).serial_number(x509.random_serial_number()).not_valid_before(now - day).not_valid_after(now + days * day).add_extension(x509.BasicConstraints(ca, None), True)
    b = b.add_extension(x509.KeyUsage(not ca, False, False, False, False, ca, ca, False, False), True)
    if not ca: b = b.add_extension(x509.ExtendedKeyUsage([ExtendedKeyUsageOID.CODE_SIGNING]), True)
    return b.sign(key, hashes.SHA256())
cmd = sys.argv[1]
if cmd == "setup":
    root = rsa.generate_private_key(65537, 2048); rn = name("Rehearsal Root"); rc = cert(rn, rn, root.public_key(), root, 3650, True); save(f"{st}/root.cer", rc.public_bytes(S.Encoding.DER))
    for tag, ou in (("g2", "G2"), ("old", "Apple Certification Authority")):
        k = rsa.generate_private_key(65537, 2048); n = name("Developer ID Certification Authority", ORGANIZATIONAL_UNIT_NAME=ou, ORGANIZATION_NAME="Apple Inc.", COUNTRY_NAME="US")
        c = cert(n, rn, k.public_key(), root, 1800, True); save(f"{st}/{tag}.cer", c.public_bytes(S.Encoding.DER)); save(f"{st}/{tag}.key", pem(k))
    k = rsa.generate_private_key(65537, 2048); n = name("Other"); save(f"{st}/other.cer", cert(n, n, k.public_key(), k, 365, False).public_bytes(S.Encoding.DER))
elif cmd == "issue":
    tag, cn, out = sys.argv[2:5]; req = x509.load_pem_x509_csr(open(os.path.expanduser("~/Downloads/OnlyMusic.certSigningRequest"), "rb").read())
    ca = x509.load_der_x509_certificate(open(f"{st}/{tag}.cer", "rb").read()); team = "ABCDE12345"
    subject = x509.Name([x509.NameAttribute(NameOID.USER_ID, team), x509.NameAttribute(NameOID.COMMON_NAME, cn), x509.NameAttribute(NameOID.ORGANIZATIONAL_UNIT_NAME, team), x509.NameAttribute(NameOID.ORGANIZATION_NAME, "测试 Person, LLC"), x509.NameAttribute(NameOID.COUNTRY_NAME, "US")])
    save(out, cert(subject, ca.subject, req.public_key(), load(f"{st}/{tag}.key"), 365, False).public_bytes(S.Encoding.DER)); print("下载好", out)
elif cmd == "key":
    k = ec.generate_private_key(ec.SECP256R1()); save(f"{st}/asc.key", pem(k)); save(sys.argv[2], pem(k)); print("下载好", sys.argv[2])
elif cmd == "token":
    e = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode(); t = int(now.timestamp())
    m = e(json.dumps({"alg": "ES256", "kid": "NEWKEY5678", "typ": "JWT"}).encode()) + "." + e(json.dumps({"iss": "69a6de70-03db-47e3-e053-5b8c7c11a4d1", "iat": t, "exp": t + 600, "aud": "appstoreconnect-v1"}).encode())
    a, b = utils.decode_dss_signature(load(f"{st}/asc.key").sign(m.encode(), ec.ECDSA(hashes.SHA256()))); print(m + "." + e(a.to_bytes(32, "big") + b.to_bytes(32, "big")))
elif cmd == "check":
    try:
        h, c, s = sys.argv[2].split("."); dec = lambda x: base64.urlsafe_b64decode(x + "=" * (-len(x) % 4)); raw = dec(s); assert len(raw) == 64, len(raw)
        load(f"{st}/asc.key").public_key().verify(utils.encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big")), f"{h}.{c}".encode(), ec.ECDSA(hashes.SHA256()))
        H, C = json.loads(dec(h)), json.loads(dec(c)); ok = H == {"alg": "ES256", "kid": "NEWKEY5678", "typ": "JWT"} and C["iss"] == "69a6de70-03db-47e3-e053-5b8c7c11a4d1" and C["aud"] == "appstoreconnect-v1" and 0 < C["exp"] - C["iat"] <= 1200
    except Exception as e: ok = False; print(repr(e), file=open(f"{st}/checks", "a"))
    print(("200" if ok else "401"), end=""); print("200" if ok else "401", file=open(f"{st}/checks", "a"))
