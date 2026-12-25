#!/usr/bin/env python3
"""Generate the Godot resources and build unsigned, individually linkable iOS libraries."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
META = json.loads((ROOT / "project.json").read_text(encoding="utf-8"))
LIBS = META["ios"]["libraries"]
GODOT_BIN = "bin/ios"
PACKAGES = {
    "Firebase": {"url": "https://github.com/firebase/firebase-ios-sdk.git", "exactVersion": "13.2.0"},
    "Amplitude": {"url": "https://github.com/amplitude/Amplitude-Swift.git", "exactVersion": "1.20.0"},
    "Apphud": {"url": "https://github.com/apphud/ApphudSDK.git", "exactVersion": "4.7.3"},
}
PRODUCTS = {
    "apphud": ["ApphudSDK"],
    "amplitude": ["AmplitudeSwift", "ApphudSDK"],
    "firebase_core": ["FirebaseCore"],
    "firebase_analitics": ["FirebaseCore", "FirebaseAnalytics"],
    "firebase_crashlitics": ["FirebaseCore", "FirebaseCrashlytics"],
    "firebase_cloud_message": ["FirebaseCore", "FirebaseMessaging"],
}
SYMBOLS = ("gdnative_init", "nativescript_init", "gdnative_terminate")
ARCHS = {"iphoneos": ["arm64"], "iphonesimulator": ["arm64", "x86_64"]}


def run(*cmd, cwd=ROOT, capture=False):
    return subprocess.run(cmd, check=True, cwd=cwd, text=True,
                          stdout=subprocess.PIPE if capture else None).stdout


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8", newline="\n")


def validate(lib, api, source):
    def require(condition, key):
        if not condition:
            raise ValueError(f"{lib}: invalid {key}")

    require(re.fullmatch(r"[a-z][a-z0-9_]*", lib), lib)
    require(re.fullmatch(r"[A-Za-z]\w*", api["class"]), "class")
    for selector in (f"@objc(RMB_{lib})", "@objc(initWithEmit:)", "@objc(call:args:)", "func close()"):
        require(selector in source, selector)
    for name, arity in api["methods"].items():
        bounds = [arity, arity] if isinstance(arity, int) else arity
        require(len(bounds) == 2 and 0 <= bounds[0] <= bounds[1], name)
        require(f'"{name}"' in source or (lib == "firebase_crashlitics" and name == "try_call"), name)
    for name, args in api["signals"].items():
        require(len(args) <= 8, name)
        for label, kind in args:
            require(label and kind in ("int", "bool", "real", "string", "array", "dictionary"), name)
    for name, prop in api.get("properties", {}).items():
        require(prop["type"] == "int" and api["methods"][prop["get"]] == 0
                and api["methods"][prop["set"]] == 1, name)


def generate(lib, work, dist):
    service = ROOT / "Services" / lib
    api = json.loads((service / "api.json").read_text(encoding="utf-8"))
    validate(lib, api, (service / "Service.swift").read_text(encoding="utf-8"))
    prefix = f"rmb_{lib}_"
    literal = json.dumps(json.dumps(api, separators=(",", ":")))
    write(work / f"{lib}.m", f'''#define RMB_SERVICE RMB_{lib}
#define RMB_INSTANCE RMBInstance_{lib}
#define RMB_INIT {prefix}gdnative_init
#define RMB_REGISTER {prefix}nativescript_init
#define RMB_TERMINATE {prefix}gdnative_terminate
#define RMB_JSON @{literal}
#include "NativeScript.h"
''')
    folder = dist / "godot" / GODOT_BIN / lib
    resource = f"res://{GODOT_BIN}/{lib}"
    write(folder / f"{lib}.gdnlib", f'''[general]
singleton=false
load_once=true
symbol_prefix="{prefix}"
reloadable=false

[entry]
iOS="{resource}/lib{lib}.a"
''')
    write(folder / f"{lib}.gdns", f'''[gd_resource type="NativeScript" load_steps=2 format=2]

[ext_resource path="{resource}/{lib}.gdnlib" type="GDNativeLibrary" id=1]

[resource]
class_name = "{api["class"]}"
library = ExtResource( 1 )
''')
    # A PCK-only host does not receive the symbol table emitted by the Godot iOS exporter.
    exports = [prefix + symbol for symbol in SYMBOLS]
    declarations = "".join(f'extern "C" void {symbol}(void *);\n' for symbol in exports)
    registrations = "".join(
        f'    register_dynamic_symbol(const_cast<char *>("{s}"), reinterpret_cast<void *>(&{s}));\n'
        for s in exports)
    write(dist / "host/registration" / f"{lib}.cpp", declarations + f'''
extern void register_dynamic_symbol(char *, void *);
extern void add_ios_init_callback(void (*)());
namespace {{
void registerLibrary() {{
{registrations}}}
struct Register {{ Register() {{ add_ios_init_callback(registerLibrary); }} }} startup;
}}
''')
    return api


def dependencies(products):
    # XcodeGen defaults to a target-order dependency for static libraries.
    # Swift needs the product in the frameworks phase to import Clang module maps.
    return [{"package": next(k for k in PACKAGES if product.startswith(k)),
             "product": product, "link": True} for product in sorted(set(products))]


def prepare(work, dist, headers, archive_only=False):
    targets, contracts = {}, {}
    for lib in LIBS:
        contracts[lib] = generate(lib, work, dist)
        sources = list((ROOT / "Services" / lib).glob("*.swift"))
        if lib.startswith("firebase_") and lib != "firebase_core":
            sources.append(ROOT / "Services/firebase_core/Configure.swift")
        sources.append(work / f"{lib}.m")
        targets[lib] = {
            "platform": "iOS", "type": "library.static",
            "sources": [{"path": str(path)} for path in sources],
            "settings": {"HEADER_SEARCH_PATHS": ["$(inherited)", str(headers), str(ROOT / "Bridge")],
                         "PRODUCT_MODULE_NAME": "RMB_" + lib},
            "dependencies": dependencies(PRODUCTS.get(lib, [])),
        }
    if len(set(c["class"] for c in contracts.values())) != len(LIBS):
        raise ValueError("Duplicate GDNative class or library")
    write(dist / "contracts.json", json.dumps(contracts, indent=2) + "\n")
    write(dist / "packages.json", json.dumps({"packages": PACKAGES, "products": PRODUCTS}, indent=2) + "\n")
    spec = {"name": "RMB", "packages": PACKAGES, "targets": targets,
            "settings": {"SWIFT_VERSION": "5.0", "CLANG_ENABLE_OBJC_ARC": "YES",
                         "IPHONEOS_DEPLOYMENT_TARGET": META["ios"]["deployment_target"]},
            "schemes": {"Services": {"build": {"targets": {lib: "all" for lib in LIBS}}}}}
    if not archive_only:
        add_link_check(spec, work, dist)
    write(work / "project.json", json.dumps(spec, indent=2))
    print(f'{len(contracts)} libraries, {sum(len(c["methods"]) for c in contracts.values())} methods, '
          f'{sum(len(c["signals"]) for c in contracts.values())} signals', flush=True)


def add_link_check(spec, work, dist):
    # Resolve all statically linked entry points and SDK symbols together.
    calls = "".join(f"extern void rmb_{lib}_{s}(void *);\n" for lib in LIBS for s in SYMBOLS)
    refs = ",\n".join(f"    rmb_{lib}_{s}" for lib in LIBS for s in SYMBOLS)
    write(work / "link.m", calls + "void (*volatile entries[])(void *) = {\n" + refs +
          "\n};\nint main(void) { return entries[0] == 0; }\n")
    write(work / "LinkSwift.swift", "import Foundation\n")
    # Match the two symbols supplied by the stock Godot iOS template at final link.
    write(work / "Registry.cpp", "void register_dynamic_symbol(char *, void *) {}\n"
          "void add_ios_init_callback(void (*callback)()) { callback(); }\n")
    # Link the same thin archives that ship, without the intermediate Xcode targets.
    archive_paths = " ".join(
        f'"$(SRCROOT)/standalone/$(CONFIGURATION)$(EFFECTIVE_PLATFORM_NAME)/lib{lib}.a"'
        for lib in LIBS)
    spec["targets"]["LinkCheck"] = {
        "platform": "iOS", "type": "application",
        "sources": [{"path": filename} for filename in
                    ("link.m", "LinkSwift.swift", "Registry.cpp", str(ROOT / "Host"),
                     str(dist / "host/registration"))],
        "settings": {"GENERATE_INFOPLIST_FILE": "YES", "PRODUCT_BUNDLE_IDENTIFIER": "org.rmb.linkcheck",
                     "OTHER_LDFLAGS": "$(inherited) -ObjC " + archive_paths, "DEAD_CODE_STRIPPING": "NO"},
        "dependencies": dependencies(p for products in PRODUCTS.values() for p in products),
    }
    spec["schemes"]["RMB"] = {"build": {"targets": {"LinkCheck": "all"}}}


def check_package(work, dist, lib, archives):
    bundle = dist / "xcframeworks" / f"{lib}.xcframework"
    slices = plistlib.loads((bundle / "Info.plist").read_bytes())["AvailableLibraries"]
    variants = {entry.get("SupportedPlatformVariant", "device"): entry for entry in slices}
    if len(slices) != 2 or set(variants) != {"device", "simulator"}:
        raise ValueError(f"Incorrect platform variants: {lib}")
    for (platform, sdk), archive in zip([("device", "iphoneos"), ("simulator", "iphonesimulator")], archives):
        entry = variants[platform]
        binary = bundle / entry["LibraryIdentifier"] / entry["LibraryPath"]
        if (sorted(entry["SupportedArchitectures"]) != ARCHS[sdk] or entry["SupportedPlatform"] != "ios"
                or binary.read_bytes() != archive.read_bytes()):
            raise ValueError(f"Incorrect archive in {lib} ({platform})")
        run("xcrun", "lipo", archive, "-verify_arch", *ARCHS[sdk])
        for arch in ARCHS[sdk]:
            symbols = set(run("xcrun", "nm", "-arch", arch, "-gjU", archive, capture=True).splitlines())
            for suffix in SYMBOLS:
                if f"_rmb_{lib}_{suffix}" not in symbols:
                    raise ValueError(f"Missing exported symbol: {archive} {arch} {suffix}")
        # Attribution is usable on its own. Prove that its packaged slice does not
        # depend on any other plugin, Swift package or Godot engine source.
        if lib != "ad_service":
            continue
        for arch in ARCHS[sdk]:
            target = arch + "-apple-ios" + META["ios"]["deployment_target"]
            if platform == "simulator":
                target += "-simulator"
            sysroot = run("xcrun", "--sdk", sdk, "--show-sdk-path", capture=True).strip()
            write(work / "standalone.cpp", '#include "Registry.cpp"\n'
                  f'#include "{dist}/host/registration/ad_service.cpp"\nint main() {{ return 0; }}\n')
            run("xcrun", "clang++", "-target", target, "-isysroot", sysroot, "-c",
                "standalone.cpp", "-o", "standalone.o", cwd=work)
            run("xcrun", "swiftc", "-target", target, "-sdk", sysroot, "-parse-as-library",
                "LinkSwift.swift", "standalone.o", binary, "-Xlinker", "-ObjC", "-framework",
                "AdServices", "-framework", "CoreFoundation", "-lc++", "-o", f"standalone-{sdk}-{arch}", cwd=work)


def archive_slice(intermediates, output, lib, arch):
    objects = sorted((intermediates / f"{lib}.build/Objects-normal" / arch).glob("*.o"))
    if len(objects) < 2:
        raise ValueError(f"Missing Swift or Objective-C objects for {lib} ({arch}): {objects}")
    archive = output / arch / f"lib{lib}.a"
    archive.parent.mkdir(exist_ok=True)
    run("xcrun", "libtool", "-static", "-o", archive, *objects)
    actual = run("xcrun", "ar", "-t", archive, capture=True).splitlines()
    members = [name for name in actual if not name.startswith("__.SYMDEF")]
    if sorted(members) != sorted(obj.name for obj in objects):
        raise ValueError(f"Unexpected archive members in {archive}: {members}")
    print(f"{lib} ({output.name}, {arch}): {members}", flush=True)
    return archive


def archive_services(work, sdk):
    # Xcode merges SwiftPM objects into static targets. Only the files compiled in
    # the target's own Objects-normal directory belong to the redistributable plugin.
    configuration = f"Release-{sdk}"
    intermediates = work / "DerivedData/Build/Intermediates.noindex/RMB.build" / configuration
    output = work / "standalone" / configuration
    output.mkdir(parents=True)
    for lib in LIBS:
        slices = [archive_slice(intermediates, output, lib, arch) for arch in ARCHS[sdk]]
        archive = output / f"lib{lib}.a"
        if len(slices) == 1:
            shutil.copy2(slices[0], archive)
        else:
            run("xcrun", "lipo", "-create", *slices, "-output", archive)
    return output


def build(work, dist, headers, archive_only=False):
    revision = META["compatibility"]["headers"]
    if not headers.exists():
        run("git", "clone", "--no-checkout", "https://github.com/godotengine/godot-headers.git", headers)
        run("git", "checkout", "--detach", revision, cwd=headers)
    if run("git", "rev-parse", "HEAD", cwd=headers, capture=True).strip() != revision:
        raise ValueError("Wrong Godot headers revision")
    run("xcodegen", "generate", "--spec", "project.json", cwd=work)
    products = {}
    for sdk, destination in (("iphoneos", "iOS"), ("iphonesimulator", "iOS Simulator")):
        options = ["-quiet", "-project", "RMB.xcodeproj", "-configuration", "Release",
                   "-destination", f"generic/platform={destination}",
                   "-derivedDataPath", work / "DerivedData", "CODE_SIGNING_ALLOWED=NO",
                   "ONLY_ACTIVE_ARCH=NO", "ARCHS=" + " ".join(ARCHS[sdk])]
        run("xcodebuild", "-scheme", "Services", *options, "build", cwd=work)
        products[sdk] = archive_services(work, sdk)
        if not archive_only:
            run("xcodebuild", "-scheme", "RMB", *options, "build", cwd=work)
    (dist / "xcframeworks").mkdir(exist_ok=True)
    for lib in LIBS:
        archives = [folder / f"lib{lib}.a" for folder in products.values()]
        shutil.copy2(archives[0], dist / "godot" / GODOT_BIN / lib)
        run("xcodebuild", "-create-xcframework", "-library", archives[0], "-library", archives[1],
            "-output", dist / "xcframeworks" / f"{lib}.xcframework")
        if not archive_only:
            check_package(work, dist, lib, archives)
    lock = work / "RMB.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    if lock.is_file():
        shutil.copy2(lock, dist)
    if set(LIBS).intersection({"apple_event", "apn", "firebase_cloud_message", "firebase_crashlitics"}):
        shutil.copytree(ROOT / "Host", dist / "host", dirs_exist_ok=True)
    shutil.copy2(ROOT / "README.md", dist)
    sums = "".join(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.relative_to(dist)}\n"
                   for path in sorted(dist.rglob("*")) if path.is_file() and path.name != "SHA256SUMS")
    write(dist / "SHA256SUMS", sums)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--prepare-only", action="store_true")
    parser.add_argument("--library", choices=LIBS, help="Package one service without the link-check app")
    parser.add_argument("--work", type=Path, default=ROOT / ".build")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    parser.add_argument("--headers", type=Path)
    args = parser.parse_args()
    archive_only = args.library is not None
    if archive_only:
        LIBS = [args.library]
        PRODUCTS = {lib: products for lib, products in PRODUCTS.items() if lib in LIBS}
        needed = {d["package"] for d in dependencies(PRODUCTS.get(args.library, []))}
        PACKAGES = {key: value for key, value in PACKAGES.items() if key in needed}
    args.work.mkdir(exist_ok=True, parents=True)
    work = Path(tempfile.mkdtemp(prefix="ios-", dir=args.work.resolve()))
    headers = (args.headers or args.work / "godot-headers").resolve()
    dist = args.output.resolve()
    if dist.exists() and any(dist.iterdir()):
        parser.error("Choose an empty output directory")
    staged = work / "package"
    prepare(work, staged, headers, archive_only)
    if not args.prepare_only:
        build(work, staged, headers, archive_only)
    shutil.copytree(staged, dist, dirs_exist_ok=True)
    print(f"Generated files: {work}\nDistribution: {dist}")
