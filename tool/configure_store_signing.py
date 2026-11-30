import os, re, sys, plistlib
from pathlib import Path

def match_brace(text, opening):
    depth = 0
    quoted = escaped = False
    for i in range(opening, len(text)):
        c = text[i]
        if quoted:
            if escaped: escaped = False
            elif c == "\\\\": escaped = True
            elif c == '"': quoted = False
        elif c == '"': quoted = True
        elif c == "{": depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0: return i
    raise ValueError("Unbalanced configuration block")

def android(root):
    p = root / "android/app/build.gradle.kts"
    if not p.is_file(): raise FileNotFoundError("Generated Android Kotlin Gradle file missing")
    s = p.read_text()
    m = re.search(r"(?m)^android\\s*\\{", s)
    if not m: raise ValueError("android block missing")
    a = s.find("{", m.start()); z = match_brace(s, a)
    block = s[m.start():z+1]
    bm = re.search(r"(?m)^\\s*buildTypes\\s*\\{", block)
    if not bm: raise ValueError("buildTypes block missing")
    bo = block.find("{", bm.start()); bz = match_brace(block, bo)
    bt = block[bo:bz+1]
    rm = re.search(r'(?m)^\\s*(?:getByName\\("release"\\)|create\\("release"\\)|release)\\s*\\{', bt)
    if not rm: raise ValueError("release build type missing")
    ro = bt.find("{", rm.start()); rz = match_brace(bt, ro)
    rel = bt[ro:rz+1]
    assignment = 'signingConfig = signingConfigs.getByName("release")'
    if re.search(r"signingConfig\\s*=", rel):
        rel = re.sub(r"signingConfig\\s*=\\s*[^\\n]+", assignment, rel, count=1)
    else: rel = rel[:-1] + "\\n            " + assignment + "\\n        }"
    bt = bt[:ro] + rel + bt[rz+1:]
    if "TESTAGRAM_ANDROID_KEYSTORE_PATH" not in block:
        signing = '''    signingConfigs {
        create("release") {
            storeFile = file(System.getenv("TESTAGRAM_ANDROID_KEYSTORE_PATH") ?: error("Android keystore path missing"))
            storePassword = System.getenv("TESTAGRAM_ANDROID_STORE_PASSWORD") ?: error("Android store password missing")
            keyAlias = System.getenv("TESTAGRAM_ANDROID_KEY_ALIAS") ?: error("Android key alias missing")
            keyPassword = System.getenv("TESTAGRAM_ANDROID_KEY_PASSWORD") ?: error("Android key password missing")
        }
    }

'''
        btpos = block.find("buildTypes")
        block = block[:btpos] + signing + block[btpos:]
        # Recompute offsets after inserting signing config.
        bm = re.search(r"(?m)^\\s*buildTypes\\s*\\{", block); bo = block.find("{", bm.start()); bz = match_brace(block, bo)
        block = block[:bo] + bt + block[bz+1:]
    else:
        block = block[:bo] + bt + block[bz+1:]
    p.write_text(s[:m.start()] + block + s[z+1:])

def ios(root):
    p = root / "ios/Runner.xcodeproj/project.pbxproj"
    if not p.is_file(): raise FileNotFoundError("Generated iOS Runner project missing")
    team = os.environ.get("TESTAGRAM_IOS_TEAM_ID", "").strip()
    bundle = os.environ.get("TESTAGRAM_IOS_BUNDLE_ID", "com.testagram.app").strip()
    profile = os.environ.get("TESTAGRAM_IOS_PROFILE_NAME", "").strip()
    if not re.fullmatch(r"[A-Z0-9]{10}", team): raise ValueError("Invalid Apple Team ID")
    if not re.fullmatch(r"[A-Za-z0-9.-]+", bundle) or not profile: raise ValueError("Bundle ID or provisioning profile name missing")
    s = p.read_text()
    pat = re.compile(r"(/\\* (Debug|Release|Profile) \\*/ = \\{\\s*isa = XCBuildConfiguration;.*?buildSettings = \\{)(.*?)(\\n\\s*\\};\\s*name = \\2;)", re.S)
    found = set()
    def replace(m):
        name, body = m.group(2), m.group(3)
        if f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};" not in body: return m.group(0)
        found.add(name)
        if name in ("Release", "Profile"):
            vals = {"CODE_SIGN_STYLE":"Manual", "DEVELOPMENT_TEAM":team, "CODE_SIGN_IDENTITY":"Apple Distribution", "PROVISIONING_PROFILE_SPECIFIER":profile}
            for key, value in vals.items():
                line = f"                    {key} = {value};"
                if re.search(rf"(?m)^\\s*{key}\\s*=", body):
                    body = re.sub(rf"(?m)^\\s*{key}\\s*=.*?;", line, body, count=1)
                else: body += "\\n" + line
        return m.group(1) + body + m.group(4)
    out = pat.sub(replace, s)
    if not {"Debug","Release","Profile"}.issubset(found): raise ValueError("Runner build configurations do not match bundle ID")
    p.write_text(out)
    export = {"method":"app-store","destination":"export","signingStyle":"manual","teamID":team,"provisioningProfiles":{bundle:profile},"stripSwiftSymbols":True}
    with (root/"ios/ExportOptions.plist").open("wb") as f: plistlib.dump(export,f,fmt=plistlib.FMT_XML,sort_keys=True)

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("android","ios"): sys.exit("Usage: configure_store_signing.py android|ios")
    try: (android if sys.argv[1]=="android" else ios)(Path.cwd())
    except Exception as e:
        print(f"::error::Signing setup failed: {e}")
        sys.exit(1)
    print(f"Configured protected {sys.argv[1]} store signing.")
