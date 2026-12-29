#!/usr/bin/env python3
"""界面文字的翻译。代码里直接写中文，中文就是翻译表的键。

    Scripts/translations.py check         每句中文是不是都有翻译，占位符对不对得上
    Scripts/translations.py build <目录>  生成各语言的 .lproj，打包时用

加一种语言：复制 Resources/en.lproj，改名成那种语言的代码，再把等号右边翻译掉。
只进记录、用户看不到的文字，在前面的注释里写上“不翻译”，会跳过紧接着的那一段。
"""
import os
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Sources/OnlyMusic"
RESOURCES = ROOT / "Resources"
SOURCE_LANGUAGE = "zh-Hans"
ENTRY = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";\s*$')
CHINESE = re.compile(r"[\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]")


class Scanner:
    """从一个 Swift 文件里找出带中文的字符串，插值换成 %@。"""

    def __init__(self, text):
        self.text, self.at, self.line = text, 0, 1
        self.calls, self.braces = [], 0
        self.skip_next_block, self.skip_until = False, None
        self.found = []

    def step(self, count=1):
        self.line += self.text.count("\n", self.at, self.at + count)
        self.at += count

    def scan(self, until=None):
        """读代码。给了 until，就读到括号退回那一层为止，用来跳过字符串里的插值。"""
        while self.at < len(self.text):
            rest = self.text[self.at:self.at + 3]
            char = rest[:1]
            if rest.startswith("//"):
                end = self.text.find("\n", self.at)
                comment = self.text[self.at:end]
                if "不翻译" in comment:
                    begin = self.text.rfind("\n", 0, self.at) + 1
                    if self.text[begin:self.at].strip():
                        self.found = [item for item in self.found if item[0] != self.line]
                    else:
                        self.skip_next_block = True
                self.step(end - self.at)
            elif rest.startswith('#"'):
                self.step(self.text.index('"#', self.at + 2) + 2 - self.at)
            elif char == '"':
                self.string('"""' if rest == '"""' else '"')
            elif char == "(":
                self.calls.append(re.search(r"[\w.]*$", self.text[max(0, self.at - 60):self.at]).group())
                self.step()
            elif char == ")":
                if self.calls:
                    self.calls.pop()
                self.step()
                if len(self.calls) == until:
                    return
            elif char == "{":
                self.braces += 1
                if self.skip_next_block and self.skip_until is None:
                    self.skip_until, self.skip_next_block = self.braces, False
                self.step()
            elif char == "}":
                if self.skip_until == self.braces:
                    self.skip_until = None
                self.braces -= 1
                self.step()
            else:
                self.step()

    def string(self, quote):
        line, key = self.line, []
        self.step(len(quote))
        while not self.text.startswith(quote, self.at):
            if self.text.startswith("\\(", self.at):
                key.append("%@")
                self.step()
                self.scan(until=len(self.calls))
            elif self.text[self.at] == "\\":
                key.append(self.text[self.at:self.at + 2])
                self.step(2)
            else:
                key.append(self.text[self.at])
                self.step()
        self.step(len(quote))
        key = "".join(key)
        in_log = any(name.startswith("Log.") for name in self.calls)
        if CHINESE.search(key) and not in_log and self.skip_until is None:
            self.found.append((line, key))


def compiled(text, app_store):
    """去掉这个版本不会编译的代码。只认得 `#if APP_STORE` 和 `#if !APP_STORE`，行数保持不变。"""
    lines, inside, keep = [], False, True
    for line in text.split("\n"):
        word = line.split("//")[0].strip()
        if word in ("#if APP_STORE", "#if !APP_STORE"):
            inside, keep, line = True, app_store == (word == "#if APP_STORE"), ""
        elif inside and word == "#else":
            keep, line = not keep, ""
        elif inside and word == "#endif":
            inside, keep, line = False, True, ""
        lines.append(line if keep else "")
    return "\n".join(lines)


def used_keys(app_store):
    keys = {}
    for path in sorted(SOURCES.rglob("*.swift")):
        scanner = Scanner(compiled(path.read_text(encoding="utf-8"), app_store))
        scanner.scan()
        for line, key in scanner.found:
            keys.setdefault(key, f"{path.relative_to(ROOT)}:{line}")
    return keys


def read_table(path):
    table, problems = {}, []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.startswith("/*"):
            continue
        match = ENTRY.match(line)
        if not match:
            problems.append(f"{path.relative_to(ROOT)}:{number} 看不懂这一行：{line}")
        elif match[1] in table:
            problems.append(f"{path.relative_to(ROOT)}:{number} 重复：{match[1]}")
        else:
            table[match[1]] = match[2]
    return table, problems


def languages():
    return sorted(p for p in RESOURCES.glob("*.lproj") if p.stem != SOURCE_LANGUAGE)


def check():
    keys, problems = {**used_keys(True), **used_keys(False)}, []
    for folder in languages():
        table, bad = read_table(folder / "Localizable.strings")
        problems += bad
        for key, where in keys.items():
            if key not in table:
                problems.append(f"{folder.name} 没有翻译：{key}（{where}）")
        for key, value in table.items():
            if key not in keys:
                problems.append(f"{folder.name} 代码里已经没有这句：{key}")
            if len(re.findall(r"%@", key)) != len(re.findall(r"%(?:\d\$)?@", value)):
                problems.append(f"{folder.name} 占位符对不上：{key} → {value}")
    print("\n".join(problems) or f"{len(keys)} 句，{len(languages())} 种翻译，都齐了")
    return 1 if problems else 0


def build(target):
    # 每个版本只带自己用得到的文字。
    keys = used_keys(os.environ.get("APP_STORE") == "1")
    for folder in [*languages(), RESOURCES / f"{SOURCE_LANGUAGE}.lproj"]:
        shutil.copytree(folder, target / folder.name, dirs_exist_ok=True)
    for folder in languages():
        table, _ = read_table(folder / "Localizable.strings")
        lines = [f'"{key}" = "{table[key]}";' for key in keys]
        (target / folder.name / "Localizable.strings").write_text("\n".join(lines) + "\n", encoding="utf-8")
    # 中文就是键本身。没有这张表的话，系统会拿英文来顶替。
    lines = [f'"{key}" = "{key}";' for key in keys]
    (target / f"{SOURCE_LANGUAGE}.lproj/Localizable.strings").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["check"]:
        sys.exit(check())
    if sys.argv[1:2] == ["build"] and len(sys.argv) == 3:
        sys.exit(check() or build(Path(sys.argv[2])))
    sys.exit(__doc__)
