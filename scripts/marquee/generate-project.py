#!/usr/bin/env python3
"""Regenerate the Marquee target (tvOS and iOS) in project.pbxproj from the pristine upstream file.

Run from the repo after merging upstream, so Ruddarr's own targets stay exactly as upstream has them:

    python3 scripts/marquee/generate-project.py . scripts/marquee/shared-files.txt

shared-files.txt lists the files under Ruddarr/ that Marquee compiles too.
"""
import subprocess
import sys
from pathlib import Path

repo = Path(sys.argv[1])
shared = [l.strip() for l in Path(sys.argv[2]).read_text().splitlines() if l.strip() and not l.startswith("#")]
pbx_path = repo / "Ruddarr.xcodeproj/project.pbxproj"
src = subprocess.run(
    ["git", "-C", str(repo), "show", "upstream/develop:Ruddarr.xcodeproj/project.pbxproj"],
    check=True, capture_output=True, text=True,
).stdout

ID = lambda n: f"7A4D415251554545{n:08X}"  # "zMARQUEE" + counter
APP_REF, GROUP, EXC_SHARED, EXC_OWN = ID(1), ID(2), ID(3), ID(4)
SOURCES, FRAMEWORKS, RESOURCES = ID(5), ID(6), ID(7)
TARGET, CFG_LIST, CFG_DEBUG, CFG_RELEASE = ID(8), ID(9), ID(10), ID(11)
BF_NUKE, BF_SENTRY, BF_TELEMETRY = ID(12), ID(13), ID(14)
PD_NUKE, PD_SENTRY, PD_TELEMETRY = ID(15), ID(16), ID(17)
TS_REF, BF_TS_LINK, BF_TS_EMBED, EMBED = ID(18), ID(19), ID(20), ID(21)

RUDDARR_GROUP = "BBAD4CBC2FF4A8FC0066994A"


def quote(path):
    safe = all(c.isalnum() or c in "/._" for c in path)
    return path if safe else f'"{path}"'


def insert_before(text, marker, addition):
    assert text.count(marker) == 1, marker
    return text.replace(marker, addition + marker)


def replace_once(text, old, new):
    assert text.count(old) == 1, old
    return text.replace(old, new)


out = src

out = insert_before(out, "/* End PBXBuildFile section */", f"""\t\t{BF_NUKE} /* NukeUI in Frameworks */ = {{isa = PBXBuildFile; productRef = {PD_NUKE} /* NukeUI */; }};
\t\t{BF_SENTRY} /* Sentry in Frameworks */ = {{isa = PBXBuildFile; productRef = {PD_SENTRY} /* Sentry */; }};
\t\t{BF_TS_LINK} /* TailscaleKit.xcframework in Frameworks */ = {{isa = PBXBuildFile; fileRef = {TS_REF} /* TailscaleKit.xcframework */; platformFilter = ios; }};
\t\t{BF_TS_EMBED} /* TailscaleKit.xcframework in Embed Frameworks */ = {{isa = PBXBuildFile; fileRef = {TS_REF} /* TailscaleKit.xcframework */; platformFilter = ios; settings = {{ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); }}; }};
""")

out = insert_before(out, "/* End PBXCopyFilesBuildPhase section */", f"""\t\t{EMBED} /* Embed Frameworks */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 10;
\t\t\tfiles = (
\t\t\t\t{BF_TS_EMBED} /* TailscaleKit.xcframework in Embed Frameworks */,
\t\t\t);
\t\t\tname = "Embed Frameworks";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
""")

out = insert_before(out, "/* End PBXFileReference section */",
    f"\t\t{APP_REF} /* Marquee.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Marquee.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n"
    f"\t\t{TS_REF} /* TailscaleKit.xcframework */ = {{isa = PBXFileReference; lastKnownFileType = wrapper.xcframework; path = Vendor/TailscaleKit.xcframework; sourceTree = \"<group>\"; }};\n")

members = "".join(f"\t\t\t\t{quote(p)},\n" for p in sorted(shared))
out = insert_before(out, "/* End PBXFileSystemSynchronizedBuildFileExceptionSet section */", f"""\t\t{EXC_SHARED} /* PBXFileSystemSynchronizedBuildFileExceptionSet */ = {{
\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;
\t\t\tmembershipExceptions = (
{members}\t\t\t);
\t\t\ttarget = {TARGET} /* Marquee */;
\t\t}};
\t\t{EXC_OWN} /* PBXFileSystemSynchronizedBuildFileExceptionSet */ = {{
\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;
\t\t\tmembershipExceptions = (
\t\t\t\tInfo.plist,
\t\t\t);
\t\t\ttarget = {TARGET} /* Marquee */;
\t\t}};
""")

out = replace_once(out,
    "BBAD4DA72FF4A8FC0066994A /* PBXFileSystemSynchronizedBuildFileExceptionSet */, ); explicitFileTypes = {}; explicitFolders = (); path = Ruddarr;",
    f"BBAD4DA72FF4A8FC0066994A /* PBXFileSystemSynchronizedBuildFileExceptionSet */, {EXC_SHARED} /* PBXFileSystemSynchronizedBuildFileExceptionSet */, ); explicitFileTypes = {{}}; explicitFolders = (); path = Ruddarr;")

out = insert_before(out, "/* End PBXFileSystemSynchronizedRootGroup section */",
    f"\t\t{GROUP} /* Marquee */ = {{isa = PBXFileSystemSynchronizedRootGroup; exceptions = ({EXC_OWN} /* PBXFileSystemSynchronizedBuildFileExceptionSet */, ); explicitFileTypes = {{}}; explicitFolders = (); path = Marquee; sourceTree = \"<group>\"; }};\n")

out = insert_before(out, "/* End PBXFrameworksBuildPhase section */", f"""\t\t{FRAMEWORKS} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{BF_NUKE} /* NukeUI in Frameworks */,
\t\t\t\t{BF_SENTRY} /* Sentry in Frameworks */,
\t\t\t\t{BF_TS_LINK} /* TailscaleKit.xcframework in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
""")

out = replace_once(out,
    "\t\t\t\tBBAD4DAB2FF4A8FE0066994A /* NotificationService */,\n\t\t\t\tBBAD4DB52FF4A9000066994A /* Tests */,\n\t\t\t\tBBAD4DC02FF4A9020066994A /* TestFlight */,",
    f"\t\t\t\tBBAD4DAB2FF4A8FE0066994A /* NotificationService */,\n\t\t\t\t{GROUP} /* Marquee */,\n\t\t\t\t{TS_REF} /* TailscaleKit.xcframework */,\n\t\t\t\tBBAD4DB52FF4A9000066994A /* Tests */,\n\t\t\t\tBBAD4DC02FF4A9020066994A /* TestFlight */,")

out = replace_once(out,
    "\t\t\t\tBB000000000000000000AAA2 /* Tests.xctest */,\n\t\t\t);\n\t\t\tname = Products;",
    f"\t\t\t\tBB000000000000000000AAA2 /* Tests.xctest */,\n\t\t\t\t{APP_REF} /* Marquee.app */,\n\t\t\t);\n\t\t\tname = Products;")

out = insert_before(out, "/* End PBXNativeTarget section */", f"""\t\t{TARGET} /* Marquee */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {CFG_LIST} /* Build configuration list for PBXNativeTarget "Marquee" */;
\t\t\tbuildPhases = (
\t\t\t\t{SOURCES} /* Sources */,
\t\t\t\t{FRAMEWORKS} /* Frameworks */,
\t\t\t\t{RESOURCES} /* Resources */,
\t\t\t\t{EMBED} /* Embed Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tfileSystemSynchronizedGroups = (
\t\t\t\t{GROUP} /* Marquee */,
\t\t\t);
\t\t\tname = Marquee;
\t\t\tpackageProductDependencies = (
\t\t\t\t{PD_NUKE} /* NukeUI */,
\t\t\t\t{PD_SENTRY} /* Sentry */,
\t\t\t);
\t\t\tproductName = Marquee;
\t\t\tproductReference = {APP_REF} /* Marquee.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
""")

out = replace_once(out,
    "\t\t\t\t\tBBE828522B4F2C7000C1E1D9 = {\n\t\t\t\t\t\tCreatedOnToolsVersion = 15.2;\n\t\t\t\t\t};",
    f"\t\t\t\t\tBBE828522B4F2C7000C1E1D9 = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 15.2;\n\t\t\t\t\t}};\n\t\t\t\t\t{TARGET} = {{\n\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;\n\t\t\t\t\t}};")

out = replace_once(out,
    "\t\t\t\tBB000000000000000000AAA8 /* Tests */,\n\t\t\t);\n\t\t};\n/* End PBXProject section */",
    f"\t\t\t\tBB000000000000000000AAA8 /* Tests */,\n\t\t\t\t{TARGET} /* Marquee */,\n\t\t\t);\n\t\t}};\n/* End PBXProject section */")

out = insert_before(out, "/* End PBXResourcesBuildPhase section */", f"""\t\t{RESOURCES} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
""")

out = insert_before(out, "/* End PBXSourcesBuildPhase section */", f"""\t\t{SOURCES} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
""")

UPCOMING = [
    "CONCISE_MAGIC_FILE", "DEPRECATE_APPLICATION_MAIN", "DISABLE_OUTWARD_ACTOR_ISOLATION", "EXISTENTIAL_ANY",
    "FORWARD_TRAILING_CLOSURES", "GLOBAL_CONCURRENCY", "IMPLICIT_OPEN_EXISTENTIALS", "IMPORT_OBJC_FORWARD_DECLS",
    "INFER_SENDABLE_FROM_CAPTURES", "INTERNAL_IMPORTS_BY_DEFAULT", "ISOLATED_DEFAULT_VALUES",
    "MEMBER_IMPORT_VISIBILITY", "REGION_BASED_ISOLATION",
]


def config(ident, name):
    settings = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": '"App Icon & Top Shelf Image"',
        '"ASSETCATALOG_COMPILER_APPICON_NAME[sdk=iphone*]"': "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "1",
        "DEVELOPMENT_TEAM": "ZRBRMNV4P2",
        "ENABLE_PREVIEWS": "YES",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "GENERATE_INFOPLIST_FILE": "YES",
        "INFOPLIST_FILE": "Marquee/Info.plist",
        "INFOPLIST_KEY_CFBundleDisplayName": "Marquee",
        "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption": "NO",
        "INFOPLIST_KEY_LSApplicationCategoryType": '"public.app-category.entertainment"',
        "INFOPLIST_KEY_NSLocalNetworkUsageDescription": '"Marquee uses the local network to reach Radarr and Sonarr."',
        "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
        "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": '"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"',
        "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone": "UIInterfaceOrientationPortrait",
        "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
        "INFOPLIST_KEY_UIUserInterfaceStyle": "Dark",
        "LD_RUNPATH_SEARCH_PATHS": '"@executable_path/Frameworks"',
        "MARKETING_VERSION": "0.1.0",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.neilkimmett.marquee",
        "PRODUCT_NAME": '"$(TARGET_NAME)"',
        "SDKROOT": "auto",
        "SUPPORTED_PLATFORMS": '"appletvos appletvsimulator iphoneos iphonesimulator"',
        "SUPPORTS_MACCATALYST": "NO",
        "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
        "SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD": "NO",
        "SWIFT_EMIT_LOC_STRINGS": "YES",
        "SWIFT_STRICT_CONCURRENCY": "complete",
        "SWIFT_VERSION": "6.0",
        "TARGETED_DEVICE_FAMILY": '"1,2,3"',
        "TVOS_DEPLOYMENT_TARGET": "26.0",
    }
    for feature in UPCOMING:
        settings[f"SWIFT_UPCOMING_FEATURE_{feature}"] = "YES"
    if name == "Release":
        settings["VALIDATE_PRODUCT"] = "YES"
    body = "".join(f"\t\t\t\t{k} = {v};\n" for k, v in sorted(settings.items()))
    return f"""\t\t{ident} /* {name} */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
{body}\t\t\t}};
\t\t\tname = {name};
\t\t}};
"""


out = insert_before(out, "/* End XCBuildConfiguration section */", config(CFG_DEBUG, "Debug") + config(CFG_RELEASE, "Release"))

out = insert_before(out, "/* End XCConfigurationList section */", f"""\t\t{CFG_LIST} /* Build configuration list for PBXNativeTarget "Marquee" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{CFG_DEBUG} /* Debug */,
\t\t\t\t{CFG_RELEASE} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
""")

out = insert_before(out, "/* End XCSwiftPackageProductDependency section */", f"""\t\t{PD_NUKE} /* NukeUI */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = BBA54BE12B563E2000CA0F3E /* XCRemoteSwiftPackageReference "Nuke" */;
\t\t\tproductName = NukeUI;
\t\t}};
\t\t{PD_SENTRY} /* Sentry */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = BB715EBD2CCAA2AD003B12A0 /* XCRemoteSwiftPackageReference "sentry-cocoa" */;
\t\t\tproductName = Sentry;
\t\t}};
""")

# packages inherit the project-level deployment target, without one they build for tvOS 100
for line in ["\t\t\t\tMACOSX_DEPLOYMENT_TARGET = 14.0;\n"]:
    assert out.count(line) == 2
    out = out.replace(line, line + "\t\t\t\tTVOS_DEPLOYMENT_TARGET = 26.0;\n")

pbx_path.write_text(out)
print(f"wrote {pbx_path} with {len(shared)} shared files")
