#!/usr/bin/env python3
"""在真的 macOS 上检查：音箱里只有音乐，其他声音不会漏进去。

两块虚拟声卡 BlackHole 分别扮演蓝牙音箱和 Mac 喇叭，放进去的声音能原样录出来。
一个 440 Hz 的音扮演音乐 App，一个 1000 Hz 的音扮演微信，然后听两边各有什么。

会改动系统权限数据库，只应在 GitHub 的一次性机器上运行。
"""
import functools
import json
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "dist/OnlyMusic.app"
CHECK = Path(os.environ.get("AUDIO_CHECK", ROOT / "dist/audio-check"))
OUT = Path(os.environ.get("E2E_OUT", ROOT / "dist/e2e"))
WORK = Path(tempfile.mkdtemp(prefix="onlymusic-e2e-"))
BUNDLE = "app.onlymusic"
PROGRAM = "Contents/MacOS/OnlyMusic"
SPEAKER, MAC = "BlackHole16ch_UID", "BlackHole2ch_UID"
MUSIC, CHAT = "test.onlymusic.music", "test.onlymusic.chat"
LOUD, QUIET = 0.05, 0.005
# App Store 版开着沙盒：设置不能从外面写，只能打开时带进去；记录不能写到别处，只能写到标准输出。
STORE = os.environ.get("APP_STORE") == "1"
REPEATS = int(os.environ.get("E2E_REPEATS", 6))

results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok), detail))
    print(f"{'✅' if ok else '❌'} {name}{'：' + detail if detail else ''}", flush=True)
    return ok


def run(*args, **kwargs):
    kwargs.setdefault("timeout", 30)
    return subprocess.run([str(a) for a in args], capture_output=True, text=True, **kwargs)


def default_output(uid=None):
    result = run(CHECK, "default-output", *([uid] if uid else []))
    if result.returncode:
        sys.exit(f"改不了系统输出：{result.stderr}")
    return result.stdout.strip()


def wait_for(condition, seconds, step=0.05):
    deadline = time.time() + seconds
    while time.time() < deadline:
        if value := condition():
            return value
        time.sleep(step)
    return condition()


# ---- 权限 ----

@functools.cache
def permission_databases():
    """系统现在用着的权限数据库。macOS 27 换了位置，所以直接问正在用它的进程。"""
    listing = run("sudo", "lsof", "-c", "tccd", "-Fn").stdout.splitlines()
    return sorted({line[1:] for line in listing if line.startswith("n/") and line.endswith("com.apple.TCC/TCC.db")})


def set_permission(app, bundle, allowed, service="kTCCServiceAudioCapture"):
    """写好用户在弹窗或系统设置里允许、不允许之后的结果。"""
    text = run("codesign", "-d", "-r-", app)
    requirement = re.search(r"designated => (.+)", text.stdout + text.stderr).group(1)
    blob = WORK / "req.bin"
    run("csreq", "-r-", "-b", blob, input=requirement)
    code = blob.read_bytes().hex()
    sql = (
        "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version,"
        " csreq, indirect_object_identifier, flags, last_modified) VALUES"
        f" ('{service}', '{bundle}', 0, {2 if allowed else 0}, 2, 1, X'{code}', 'UNUSED', 0, {int(time.time())});"
    )
    for database in permission_databases():
        result = run("sudo", "sqlite3", database, sql)
        print(f"  {'已写入' if result.returncode == 0 else '没能写入'} {database} {result.stderr.strip()}")
    run("sudo", "killall", "-9", "tccd")
    time.sleep(1)


def allow_pressing_keys():
    """让测试工具能像键盘一样发出按键、点菜单栏图标。"""
    # 系统认的是“谁启动了测试”，测试机的后台程序会换名字，所以把一路启动过来的程序都算上。
    clients, pid = {"/bin/bash", str(CHECK)}, os.getpid()
    while pid > 1:
        parent, _, program = run("ps", "-o", "ppid=,comm=", "-p", pid).stdout.strip().partition(" ")
        clients.add(program.strip())
        pid = int(parent or 0)
    for database in permission_databases():
        for client in sorted(c for c in clients if c.startswith("/")):
            for service in ("kTCCServiceAccessibility", "kTCCServicePostEvent"):
                run("sudo", "sqlite3", database,
                    "INSERT OR REPLACE INTO access (service, client, client_type, auth_value, auth_reason, auth_version,"
                    f" indirect_object_identifier, flags) VALUES ('{service}', '{client}', 1, 2, 4, 1, 'UNUSED', 0);")
    # 不重启的话，系统可能还照旧的答复。
    run("sudo", "killall", "-9", "tccd")
    time.sleep(1)


# ---- 被测 App ----

settings = {}


def change_setting(key, kind=None, value=None):
    """改一项设置，像用户在界面里改过一样；不给值就是恢复默认。"""
    if STORE:
        settings.pop(key, None)
        if value is not None:
            settings[key] = f"<{'true' if value == 'YES' else 'false'}/>" if kind == "-bool" else value
    elif value is None:
        run("defaults", "delete", BUNDLE, key)
    else:
        run("defaults", "write", BUNDLE, key, kind, value)


class OnlyMusic:
    launches = 0

    def __init__(self, *arguments):
        OnlyMusic.launches += 1
        self.log = OUT / f"app-{OnlyMusic.launches}.log"
        self.log.unlink(missing_ok=True)
        if STORE:
            self.log.touch()
            arguments = [part for key, value in settings.items() for part in (f"-{key}", value)] + list(arguments)
            log = ["--env", "ONLYMUSIC_LOG=-", "--stdout", self.log]
        else:
            log = ["--env", f"ONLYMUSIC_LOG={self.log}"]
        run("open", "-n", "-g", *log, APP, *(["--args", *arguments] if arguments else []))
        self.pid = wait_for(self._find_pid, 10)
        self.started = time.time()
        if not self.pid:
            sys.exit("App 没有启动")

    @staticmethod
    def _find_pid():
        found = run("pgrep", "-f", PROGRAM).stdout.split()
        return int(found[-1]) if found else None

    def lines(self):
        return self.log.read_text(errors="replace").splitlines() if self.log.exists() else []

    def status(self):
        found = [m.group(1) for line in self.lines() if (m := re.search(r"状态：\w+ → (\w+)", line))]
        return found[-1] if found else "off"

    def cycles(self):
        found = [m.group(1) for line in self.lines() if (m := re.search(r"cycles=(\d+)", line))]
        return int(found[-1]) if found else None

    def cpu_percent(self, seconds=4):
        """一段时间里平均用了一个处理器核心的百分之几。"""
        def used():
            clock = run("ps", "-o", "cputime=", "-p", self.pid).stdout.strip()
            total = 0.0
            for part in clock.replace("-", ":").split(":"):
                total = total * 60 + float(part)
            return total
        before, started = used(), time.time()
        time.sleep(seconds)
        return 100 * (used() - before) / (time.time() - started)

    def show_log(self):
        print("\n".join("    " + line for line in self.lines()[-60:]))

    def wait_status(self, status, seconds=8):
        return bool(wait_for(lambda: self.status() == status, seconds))

    def end(self, how=signal.SIGTERM):
        try:
            os.kill(self.pid, how)
        except ProcessLookupError:
            return
        wait_for(lambda: self._find_pid() != self.pid, 5)


# ---- 扮演音乐和微信的两个 App ----

def make_tone_app(bundle):
    app = WORK / f"{bundle}.app"
    helper = app / "Contents/Frameworks/Helper.app"
    for path, identifier in ((helper, f"{bundle}.helper"), (app, bundle)):
        (path / "Contents/MacOS").mkdir(parents=True)
        shutil.copy(CHECK, path / "Contents/MacOS/tone")
        (path / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": identifier, "CFBundleName": identifier, "CFBundleExecutable": "tone",
            "CFBundlePackageType": "APPL", "LSUIElement": True,
        }))
        run("codesign", "--force", "--sign", "-", path)
    return app


def start_tone(bundle, frequency, through_helper=False, silence=0):
    command = "helper-tone" if through_helper else "tone"
    run("open", "-n", "-g", WORK / f"{bundle}.app", "--args", command, frequency, silence)
    if not wait_for(lambda: run("pgrep", "-f", f"{bundle}.app").stdout.strip(), 5):
        sys.exit(f"{bundle} 没有启动")


def press_play_pause(bundle):
    run("pkill", "-USR1", "-f", f"{bundle}.app")


def stop_tone(bundle):
    run("pkill", "-f", f"{bundle}.app")


# ---- 听 ----

class Listening:
    def __init__(self, seconds):
        self.file = WORK / f"listen-{time.time()}.json"
        self.process = subprocess.Popen(
            [str(CHECK), "listen", str(seconds), str(self.file), SPEAKER, MAC], stderr=subprocess.PIPE, text=True)
        self.seconds = seconds

    def finish(self):
        _, error = self.process.communicate(timeout=self.seconds + 20)
        if self.process.returncode:
            sys.exit(f"录音失败：{error}")
        self.data = json.loads(self.file.read_text())
        shutil.copy(self.file, OUT / self.file.name)
        return self

    def level(self, device, column, start=None, end=None):
        """一段时间里某个音的典型响度（中位数）。"""
        values = sorted(b[column] for b in self.data[device]["blocks"]
                        if (start is None or b[0] >= start) and (end is None or b[0] < end))
        return values[len(values) // 2] if values else 0.0

    def seconds_heard(self, device, column, start=None, end=None):
        return sum(0.05 for b in self.data[device]["blocks"]
                   if b[column] > 0.01 and (start is None or b[0] >= start) and (end is None or b[0] < end))

    def timeline(self):
        """每 50 毫秒一格：空=安静，乐=只有音乐，微=只有微信，混=都有。"""
        rows = []
        for device, label in ((SPEAKER, "音箱"), (MAC, "Mac ")):
            cells = "".join({(0, 0): "·", (1, 0): "乐", (0, 1): "微", (1, 1): "混"}[b[1] > 0.01, b[2] > 0.01]
                            for b in self.data[device]["blocks"])
            rows.append(f"    {label} {cells}")
        return "\n".join(rows)


def describe(rec, start=None, end=None):
    music = [rec.level(d, 1, start, end) for d in (SPEAKER, MAC)]
    chat = [rec.level(d, 2, start, end) for d in (SPEAKER, MAC)]
    return music, chat, (f"音箱里 音乐 {music[0]:.3f} 微信 {chat[0]:.3f}；"
                         f"Mac 里 音乐 {music[1]:.3f} 微信 {chat[1]:.3f}")


def separated(rec, start=None, end=None):
    music, chat, text = describe(rec, start, end)
    return music[0] > LOUD and chat[0] < QUIET and music[1] < QUIET and chat[1] > LOUD, text


def together(rec, where, start=None, end=None):
    index = (SPEAKER, MAC).index(where)
    music, chat, text = describe(rec, start, end)
    ok = music[index] > LOUD and chat[index] > LOUD and music[1 - index] < QUIET and chat[1 - index] < QUIET
    return ok, text


def listen(seconds):
    return Listening(seconds).finish()


def wait_separated(seconds):
    """等到分得开为止。第一次接管没成功时，App 会隔一秒再试，所以给它几秒。"""
    deadline = time.time() + seconds
    while True:
        ok, text = separated(listen(0.6))
        if ok or time.time() > deadline:
            return ok, text


def photograph(name):
    """再打开一次 App 会弹出面板，拍下来看界面对不对。"""
    run("open", APP)
    time.sleep(1.5)
    run("screencapture", "-x", OUT / f"{name}.png")


# ---- 测试 ----

def prepare():
    OUT.mkdir(parents=True, exist_ok=True)
    devices = run(CHECK, "devices").stdout
    print(devices)
    if SPEAKER not in devices or MAC not in devices:
        sys.exit("没有装好 BlackHole 虚拟声卡")
    for bundle in (MUSIC, CHAT):
        make_tone_app(bundle)
    if STORE:
        settings.update(isOn="YES", speakerUID=SPEAKER, speakerName="测试音箱",
                        musicApps=f'({{id = "{MUSIC}"; name = "测试音乐";}})')
    else:
        saved = WORK / "settings.plist"
        saved.write_bytes(plistlib.dumps({
            "isOn": True, "speakerUID": SPEAKER, "speakerName": "测试音箱",
            "musicApps": [{"id": MUSIC, "name": "测试音乐", "on": True}],
        }))
        run("defaults", "import", BUNDLE, saved)
    default_output(MAC)


def dock_presence():
    """Foreground 是程序坞里有图标，UIElement 是没有。"""
    found = re.search(r'"(Foreground|UIElement)"', run("lsappinfo", "info", "-only", "ApplicationType", BUNDLE).stdout)
    return found.group(1) if found else "查不到"


def scenario_window():
    print("\n== 主窗口和程序坞")
    first = OnlyMusic()
    opened = wait_for(lambda: any("打开主窗口：home" in line for line in first.lines()), 8)
    check("打开 App 就有主窗口", opened)
    check("程序坞里有图标", dock_presence() == "Foreground", dock_presence())
    second = OnlyMusic()
    alone = wait_for(lambda: run("pgrep", "-f", PROGRAM).stdout.split() == [str(second.pid)], 8)
    check("再打开一份时，新的接手，旧的退出", alone and second.pid != first.pid)
    second.end()

    change_setting("showsDockIcon", "-bool", "NO")
    app = OnlyMusic()
    hidden = wait_for(lambda: dock_presence() == "UIElement", 5)
    check("在设置里关掉后，程序坞里没有图标", hidden, dock_presence())
    app.end()
    change_setting("showsDockIcon")


def scenario_connect_and_quit():
    print("\n== 音箱连上、macOS 抢着切输出、然后退出")
    app = OnlyMusic()
    if not check("启动后进入分流状态", app.wait_status("active"), f"状态 {app.status()}"):
        print("\n".join(app.lines()[-20:]))
        return app.end()
    start_tone(CHAT, 1000)
    rec = Listening(9)
    time.sleep(1)
    music_at = time.time()
    start_tone(MUSIC, 440)
    # 机器忙的时候，打开一个 App 要好几秒，所以等它真的开始放。
    wait_for(lambda: MUSIC in (app.lines() or [""])[-1], 6, step=0.2)
    playing_at = time.time()
    rec.finish()
    ok, text = separated(rec, playing_at + 0.5)
    check("音箱里只有音乐，Mac 里只有其他声音", ok, text)
    print(rec.timeline())
    leak = rec.seconds_heard(MAC, 1, music_at)
    check("音乐开头不会先从 Mac 喇叭冒出来", leak <= 0.5, f"约 {leak:.2f} 秒")

    # App 只在音箱刚连上的十秒里抢回来，刚启动也算刚连上。之后再切，就是用户自己的意思。
    app.end()
    app = OnlyMusic()
    app.wait_status("active")
    time.sleep(1)
    rec = Listening(6)
    time.sleep(1)
    switch_at = time.time()
    default_output(SPEAKER)
    back = wait_for(lambda: default_output() == MAC, 3)
    back_after = time.time() - switch_at
    rec.finish()
    if not check("系统自动切到音箱后，马上切回来", back,
                 f"{back_after:.2f} 秒内，离启动 {switch_at - app.started:.1f} 秒"):
        app.show_log()
    leak = rec.seconds_heard(SPEAKER, 2, switch_at)
    check("切换瞬间漏进音箱的其他声音很短", leak <= 0.6, f"约 {leak:.2f} 秒")
    ok, text = separated(rec, switch_at + 1.5)
    if not check("切回来后仍然分得开", ok, text):
        print(rec.timeline())
        app.show_log()
    usage = app.cpu_percent()
    check("占用处理器不多", usage < 8, f"{usage:.1f}%")
    photograph("面板-正在播放")

    app.end()
    check("退出后还原系统输出", default_output() == SPEAKER, default_output())
    ok, text = together(listen(1.5), SPEAKER)
    check("退出后所有声音回到系统设置的地方", ok, text)


def scenario_manual_idle_crash():
    print("\n== 用户手动切换、音乐停很久、App 崩溃")
    default_output(MAC)
    app = OnlyMusic()
    if not check("再次启动", app.wait_status("active"), f"状态 {app.status()}"):
        return app.end()
    time.sleep(max(0, app.started + 11 - time.time()))
    default_output(SPEAKER)
    check("用户自己选音箱时不抢", app.wait_status("pausedByUser", 3) and default_output() == SPEAKER,
          f"状态 {app.status()}，输出 {default_output()}")
    ok, text = together(listen(1.5), SPEAKER)
    check("这时所有声音都从音箱出来", ok, text)
    default_output(MAC)
    app.wait_status("active", 3)
    time.sleep(0.5)
    ok, text = separated(listen(1.5))
    check("切走后自动恢复分流", ok, text)

    # 播放器暂停后会先输出几秒静音，再过 20 秒通道才歇。
    press_play_pause(MUSIC)
    wait_for(lambda: any("让通道歇着" in line for line in app.lines()), 45, step=0.5)
    time.sleep(1.5)
    before = app.cycles()
    time.sleep(3)
    after = app.cycles()
    check("音乐停久了，通道会歇下来", before == after, f"3 秒内处理了 {(after or 0) - (before or 0)} 批")
    held = [line.strip() for line in run("pmset", "-g", "assertions").stdout.splitlines()
            if "OnlyMusic" in line or "只放音乐" in line or "app.onlymusic" in line]
    check("不妨碍 Mac 自动睡眠", not any("PreventUserIdleSystemSleep" in line for line in held), "；".join(held))

    rec = Listening(3)
    time.sleep(0.5)
    music_at = time.time()
    press_play_pause(MUSIC)
    rec.finish()
    ok, text = separated(rec, music_at + 1.2)
    leak = rec.seconds_heard(MAC, 1, music_at)
    if not check("暂停很久再播放，照样分得开", ok, f"{text}；Mac 里漏了约 {leak:.2f} 秒"):
        print(rec.timeline())
        app.show_log()

    # 多来几遍：一半是暂停再播放，一半是退出 App 重开。macOS 26 上重开时，系统偶尔会给一个
    # 没有声音的通道，App 要能很快发现并重建。
    bad, recovered = 0, []
    for round_number in range(REPEATS):
        if round_number % 2:
            press_play_pause(MUSIC)
            time.sleep(0.6)
            press_play_pause(MUSIC)
        else:
            stop_tone(MUSIC)
            time.sleep(0.6)
            start_tone(MUSIC, 440)
        played = time.time()
        time.sleep(1.2)
        ok, text = separated(listen(0.6))
        if ok:
            continue
        print(f"    第 {round_number + 1} 次一开始不对：{text}")
        while not ok and time.time() - played < 6:
            ok, text = separated(listen(0.6))
        if ok:
            recovered.append(time.time() - played)
        else:
            bad += 1
            print(f"    六秒后还是不对：{text}")
    slowest = f"，其中 {len(recovered)} 次重建后才好，最慢 {max(recovered):.1f} 秒" if recovered else ""
    if not check(f"反复停放 {REPEATS} 次都分得开", bad == 0, f"{bad} 次不对{slowest}") or recovered:
        app.show_log()

    # 开头一直静音，App 会以为通道坏了而重建。这时重建不能漏声音，也不能耽误后面的音乐。
    # 重建时 macOS 26 偶尔又给一个没有声音的通道，App 会再重建一次，所以给它三秒。
    stop_tone(MUSIC)
    time.sleep(1.5)
    seen = len(app.lines())
    rec = Listening(10)
    started = time.time()
    start_tone(MUSIC, 440, silence=5)
    rec.finish()
    rebuilt = any("重建通道" in line for line in app.lines()[seen:])
    ok, text = separated(rec, started + 6.8, started + 7.8)
    if not ok:
        print(f"    出声后一开始不对：{text}")
        ok, text = separated(rec, started + 8.8)
        text += "，多等了两秒"
    leak = rec.seconds_heard(MAC, 1, started)
    if not check("开头静 5 秒的歌：悄悄重建过，出声后照样分得开", rebuilt and ok and leak == 0,
                 f"{'重建过' if rebuilt else '没重建'}，{text}；Mac 里漏了约 {leak:.2f} 秒"):
        print(rec.timeline())
        app.show_log()

    stop_tone(MUSIC)
    start_tone(MUSIC, 440, through_helper=True)
    ok, text = wait_separated(8)
    if not check("由附属程序出声的播放器也认得", ok, text):
        app.show_log()

    app.end(signal.SIGKILL)
    time.sleep(1)
    ok, text = together(listen(1.5), MAC)
    check("App 崩溃时音乐不会没声音", ok, text)


def scenario_system_trouble():
    print("\n== 音箱换采样率、系统音频服务重启")
    default_output(MAC)
    app = OnlyMusic()
    if not check("第三次启动", app.wait_status("active"), f"状态 {app.status()}"):
        return app.end()
    time.sleep(1)
    run(CHECK, "sample-rate", SPEAKER, "44100")
    time.sleep(3)
    rec = listen(1.5)
    ok, text = separated(rec)
    if not check("音箱换了采样率，音乐不断", ok, text):
        print(rec.timeline())
        app.show_log()
    run(CHECK, "sample-rate", SPEAKER, "48000")

    for bundle in (MUSIC, CHAT):
        stop_tone(bundle)
    run("sudo", "killall", "coreaudiod")
    time.sleep(3)
    default_output(MAC)
    start_tone(MUSIC, 440)
    start_tone(CHAT, 1000)
    time.sleep(1)
    ok, text = wait_separated(12)
    if not check("系统音频服务重启后，自己恢复分流", ok, text):
        app.show_log()
    app.end()


def volume(device):
    text = run(CHECK, "volume", device).stdout.split()
    return float(text[0]) if text else -1.0, "muted" in text


def press(key, times=1):
    for _ in range(times):
        run(CHECK, "press", key)
        time.sleep(0.3)


def both_volumes():
    (speaker, speaker_muted), (mac, mac_muted) = volume(SPEAKER), volume(MAC)
    return speaker, mac, (f"音箱 {speaker:.3f}{' 静音' if speaker_muted else ''}，"
                          f"Mac {mac:.3f}{' 静音' if mac_muted else ''}")


def scenario_volume_keys():
    print("\n== 键盘音量键")
    allow_pressing_keys()
    default_output(MAC)
    for device in (SPEAKER, MAC):
        run(CHECK, "volume", device, "0.5")
    change_setting("volumeKeys", "-string", "speaker")
    app = OnlyMusic()
    app.wait_status("active")
    time.sleep(1.5)
    press("volume-up")
    speaker, _, text = both_volumes()
    check("没有辅助功能权限时不接管", abs(speaker - 0.5) < 0.01, text)

    set_permission(APP, BUNDLE, True, service="kTCCServiceAccessibility")
    run(CHECK, "permission-changed")
    listening = wait_for(lambda: any("开始接管音量键" in line for line in app.lines()), 12)
    if not check("给了权限后，自己开始接管", listening):
        app.show_log()
    for device in (SPEAKER, MAC):
        run(CHECK, "volume", device, "0.5")
    time.sleep(1.2)
    press("volume-up", 2)
    speaker, mac, text = both_volumes()
    if not check("按两下加，音箱加两格，Mac 不变", abs(speaker - 0.625) < 0.01 and abs(mac - 0.5) < 0.01, text):
        app.show_log()
    press("volume-down", 3)
    speaker, mac, text = both_volumes()
    check("按三下减，音箱减三格，Mac 不变", abs(speaker - 0.4375) < 0.01 and abs(mac - 0.5) < 0.01, text)
    press("mute")
    muted = volume(SPEAKER)[1]
    press("mute")
    check("静音键管音箱，再按一下恢复", muted and not volume(SPEAKER)[1] and not volume(MAC)[1], both_volumes()[2])
    app.end()
    press("volume-up")
    speaker, _, text = both_volumes()
    check("退出后就放手", abs(speaker - 0.4375) < 0.01, text)

    change_setting("volumeKeys", "-string", "automatic")
    app = OnlyMusic()
    app.wait_status("active")
    wait_separated(8)
    time.sleep(1.2)
    run(CHECK, "volume", SPEAKER, "0.5")
    time.sleep(1.2)
    press("volume-up")
    speaker, _, text = both_volumes()
    check("自动：放音乐时调音箱", abs(speaker - 0.5625) < 0.01, text)
    press_play_pause(MUSIC)
    wait_for(lambda: "playing=[]" in (app.lines() or [""])[-1], 15, step=0.5)
    press("volume-up")
    speaker, _, text = both_volumes()
    check("自动：音乐停了就不碰音箱", abs(speaker - 0.5625) < 0.01, text)
    press_play_pause(MUSIC)
    app.end()
    change_setting("volumeKeys")
    for device in (SPEAKER, MAC):
        run(CHECK, "volume", device, "1")


def scenario_menu_panel():
    print("\n== 菜单栏面板")
    allow_pressing_keys()
    times = 12
    for name, language in (("中文", "zh-Hans"), ("英文", "en")):
        app = OnlyMusic("-AppleLanguages", f"({language})")
        app.wait_status("active")
        time.sleep(1.5)
        counted = run(CHECK, "menu-panel", BUNDLE, times, timeout=90)
        alive = app._find_pid() == app.pid
        detail = f"开 / 关 {counted.stdout.strip() or counted.stderr.strip()[-200:]}{'' if alive else '，App 崩溃了'}"
        if not check(f"{name}：反复开关 {times} 次都正常", alive and counted.stdout.split() == [str(times)] * 2, detail):
            app.show_log()
        app.end()


def crash_reports():
    """系统为崩溃写的报告。测试里强制结束 App 不算崩溃，不会有报告。"""
    return sorted(Path.home().glob("Library/Logs/DiagnosticReports/OnlyMusic*.ips"))


def show_crash(path):
    """崩溃报告里最有用的部分：原因，和出错时的调用。"""
    header, _, body = path.read_text().partition("\n")
    report = json.loads(body)
    print(f"    {path.name} {report.get('exception')} {report.get('asi')}")
    frames = report.get("lastExceptionBacktrace") or report["threads"][report["faultingThread"]]["frames"]
    for frame in frames[:40]:
        image = report["usedImages"][frame["imageIndex"]].get("name", "?")
        print(f"      {image}  {frame.get('symbol', hex(frame['imageOffset']))}"[:200])


def scenario_denied():
    print("\n== 用户没给权限")
    set_permission(APP, BUNDLE, allowed=False)
    default_output(MAC)
    app = OnlyMusic()
    check("提示需要权限", app.wait_status("needsPermission"), f"状态 {app.status()}")
    ok, text = together(listen(1.5), MAC)
    check("没有权限时一切照旧，音乐不会被静音", ok, text)
    photograph("面板-缺权限")

    # 正在运行的进程会一直记着“不允许”，得确认 App 自己能发现变化。
    set_permission(APP, BUNDLE, allowed=True)
    started = time.time()
    if not check("在系统设置里补上权限后，自动开始", app.wait_status("active", 10), f"{time.time() - started:.1f} 秒"):
        app.show_log()
    ok, text = wait_separated(8)
    if not check("补上权限后分得开", ok, text):
        app.show_log()

    set_permission(APP, BUNDLE, allowed=False)
    time.sleep(14)
    music, _, text = describe(listen(1))
    if not check("用着用着权限被收回，音乐不会没声音", max(music) > LOUD, f"{text}，状态 {app.status()}"):
        app.show_log()
    app.end()


def main():
    prepare()
    set_permission(APP, BUNDLE, allowed=True)
    try:
        scenario_window()
        scenario_connect_and_quit()
        scenario_manual_idle_crash()
        scenario_system_trouble()
        if not STORE:  # 商店版不带音量键
            scenario_volume_keys()
        scenario_menu_panel()
        scenario_denied()
        time.sleep(3)
        crashes = crash_reports()
        if not check("从头到尾没有崩溃过", not crashes, f"{len(crashes)} 份崩溃报告"):
            for path in crashes[:3]:
                show_crash(path)
    finally:
        for bundle in (MUSIC, CHAT):
            stop_tone(bundle)
        run("pkill", "-f", PROGRAM)
    failed = [name for name, ok, _ in results if not ok]
    version = run("sw_vers", "-productVersion").stdout.strip()
    summary = [f"### 声音测试（macOS {version}）", "", "| 结果 | 检查 | 实测 |", "|---|---|---|"]
    summary += [f"| {'✅' if ok else '❌'} | {name} | {detail} |" for name, ok, detail in results]
    (OUT / "summary.md").write_text("\n".join(summary) + "\n")
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a") as file:
            file.write("\n".join(summary) + "\n")
    print(f"\n{len(results) - len(failed)}/{len(results)} 项通过")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
