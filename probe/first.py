import sys, time, subprocess
sys.path.insert(0, "Scripts")
import e2e
from e2e import *
exec(open("probe/helpers.py").read())
ALERT = "com.apple.UserNotificationCenter"
def words(): return " ".join(l.strip() for l in ui("tree", ALERT).splitlines() if re.search("AXStaticText|AXButton", l))[:260]
e2e.prepare(); allow_pressing_keys(); grant(); start_tone(CHAT, 1000); start_tone(MUSIC, 440)
print("权限和沙盒：", run("codesign", "-d", "--entitlements", "-", APP).stdout.replace("\n", " ")[-260:]); print("链接的私有框架：", [l.strip() for l in run("otool", "-L", APP / "Contents/MacOS/OnlyMusic").stdout.splitlines() if "Private" in l])
text = run("strings", "-a", APP / "Contents/MacOS/OnlyMusic").stdout; print("不该有的字样：", [w for w in ("TCCAccess", "PrivateFrameworks", "tccutil", "/bin/sh", "github", "AXIsProcessTrusted", "CGEventTap", "ask-permission") if w in text])
app = OnlyMusic(); t = time.time(); time.sleep(4); print("★ 第一次打开，系统问：", words() or "（没有问）", "｜状态", app.status()); shot("第一次打开", full=True)
print("  点：", ui("press", ALERT, "Allow", "允许"))
for n in range(12):  # 圆点只在检测的那一小会儿出现，连拍右上角
    run("screencapture", "-x", "-R", "1600,0,320,30", WORK / f"dot{n}.png"); time.sleep(0.15)
print("★ 开始：", app.wait_status("active", 25), wait_separated(8))
run("python3", "-m", "pip", "install", "-q", "--break-system-packages", "pillow", timeout=90)
print(run("python3", "-c", f"""
from PIL import Image
for n in range(12):
    im = Image.open('{WORK}/dot' + str(n) + '.png').convert('RGB'); o = p = 0
    for r, g, b in im.getdata():
        if r > 200 and 110 < g < 190 and b < 90: o += 1
        if 60 < r < 190 and g < 130 and b > 190: p += 1
    print(n, '橙色点', o, '紫色点', p, end=' | ')
""").stdout)
services = run("sudo", "sqlite3", str(Path.home() / "Library/Application Support/com.apple.TCC/TCC.db"), f"SELECT service,auth_value FROM access WHERE client='{BUNDLE}';").stdout.split(); print("★ 问过的权限：", services)
time.sleep(2); shot("允许以后", full=True); app.end()
