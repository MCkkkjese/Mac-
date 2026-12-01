# 從小麥詞庫 data.txt 抽出所有注音音節（去聲調），產生「合法音節開頭」表給 SmartDetector 用。
import sys
src, dst = sys.argv[1], sys.argv[2]
tones = set("ˊˇˋ˙")
sylls = set()
for line in open(src, encoding="utf-8"):
    parts = line.split()
    if len(parts) < 2 or parts[0].startswith("_"):
        continue
    for s in parts[0].split("-"):
        s = "".join(c for c in s if c not in tones)
        if s and all(0x3105 <= ord(c) <= 0x312F for c in s):
            sylls.add(s)
prefixes = set()
for s in sylls:
    for i in range(1, len(s) + 1):
        prefixes.add(s[:i])
with open(dst, "w", encoding="utf-8") as f:
    f.write("// 自動產生：gen_prefixes.py。所有合法注音音節（不含聲調）及其開頭。\n#pragma once\n")
    f.write("static const char *kSmartSyllablePrefixes[] = {\n")
    for p in sorted(prefixes):
        f.write(f'    "{p}",\n')
    f.write("};\n")
print(len(sylls), "syllables,", len(prefixes), "prefixes")
