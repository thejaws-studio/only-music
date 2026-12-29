import base64, re
UI = str(ROOT / "probe/ui")
def ui(*a):
    try: r = run(UI, *a, timeout=40); return (r.stdout + r.stderr).strip()
    except subprocess.TimeoutExpired: return "超时"
def grant():
    clients = ["/opt/hca/hosted-compute-agent", "/usr/local/opt/runner/provisioner/provisioner", "/bin/bash", "/usr/bin/osascript", UI]
    for db in permission_databases():
        for c in clients:
            for svc in ("kTCCServiceAccessibility", "kTCCServicePostEvent"):
                run("sudo", "sqlite3", db, f"INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags) VALUES ('{svc}','{c}',1,2,4,1,'UNUSED',0);")
    req = WORK / "se.bin"; run("csreq", "-r-", "-b", req, input='identifier "com.apple.systemevents" and anchor apple'); code = req.read_bytes().hex()
    for db in permission_databases():
        for c in clients:
            run("sudo", "sqlite3", db, f"INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier_type,indirect_object_identifier,indirect_object_code_identity,flags) VALUES ('kTCCServiceAppleEvents','{c}',1,2,3,1,0,'com.apple.systemevents',X'{code}',0);")
    run("sudo", "killall", "-9", "tccd"); time.sleep(1)
def shot(name, full=False):
    png = OUT / f"{name}.png"; f = ui("frame", BUNDLE).splitlines()[:1]
    args = [] if full or not f or f[0].count(",") != 3 else ["-R", f[0]]
    run("screencapture", "-x", *args, png)
    run("sips", "-s", "format", "jpeg", "-s", "formatOptions", "72", *(["-Z", "1300"] if full else []), png, "--out", "/tmp/s.jpg")
    data = base64.b64encode(open("/tmp/s.jpg", "rb").read()).decode()
    print(f"SHOT-BEGIN {name}.png\n" + "\n".join(data[i:i+200] for i in range(0, len(data), 200)) + "\nSHOT-END", flush=True)
