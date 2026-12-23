#!/usr/bin/env python3
"""
Patch Atlas.xcodeproj/project.pbxproj to add AtlasWidgetExtension target.

UUID map:
  AA00110000000000000001AA  AtlasWidgetExtension.appex  (PBXFileReference)
  AA00110000000000000002AA  Widget Sources phase         (PBXSourcesBuildPhase)
  AA00110000000000000003AA  Widget Frameworks phase      (PBXFrameworksBuildPhase)
  AA00110000000000000004AA  Widget Resources phase       (PBXResourcesBuildPhase)
  AA00110000000000000005AA  Widget target                (PBXNativeTarget)
  AA00110000000000000006AA  Widget config list           (XCConfigurationList)
  AA00110000000000000007AA  Widget Debug config          (XCBuildConfiguration)
  AA00110000000000000008AA  Widget Release config        (XCBuildConfiguration)
  AA00110000000000000009AA  Widget folder group          (PBXFileSystemSynchronizedRootGroup)
  AA0011000000000000000AAA  Embed App Extensions phase   (PBXCopyFilesBuildPhase)
  AA0011000000000000000BAA  appex build file in embed    (PBXBuildFile)
  AA0011000000000000000CAA  Target dependency            (PBXTargetDependency)
  AA0011000000000000000DAA  Container item proxy         (PBXContainerItemProxy)
  AA0011000000000000000EAA  WorkoutActivityAttributes.swift ref (PBXFileReference)
  AA0011000000000000000FAA  WA.swift build file          (PBXBuildFile)
"""

import sys

PROJECT = "Atlas.xcodeproj/project.pbxproj"

with open(PROJECT, "r") as f:
    c = f.read()

original = c

def replace_once(old, new, content):
    if old not in content:
        print(f"ERROR: Could not find:\n{old[:120]!r}")
        sys.exit(1)
    count = content.count(old)
    if count > 1:
        print(f"WARNING: Found {count} occurrences of the pattern; replacing first only")
    return content.replace(old, new, 1)

# ── 1. PBXBuildFile section ───────────────────────────────────────────────────
c = replace_once(
    "/* End PBXBuildFile section */",
    "\t\tAA0011000000000000000BAA /* AtlasWidgetExtension.appex in Embed App Extensions */ = {isa = PBXBuildFile; fileRef = AA00110000000000000001AA /* AtlasWidgetExtension.appex */; settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); }; };\n"
    "\t\tAA0011000000000000000FAA /* WorkoutActivityAttributes.swift in Sources */ = {isa = PBXBuildFile; fileRef = AA0011000000000000000EAA /* WorkoutActivityAttributes.swift */; };\n"
    "/* End PBXBuildFile section */",
    c
)

# ── 2. PBXContainerItemProxy section ─────────────────────────────────────────
c = replace_once(
    "/* End PBXContainerItemProxy section */",
    "\t\tAA0011000000000000000DAA /* PBXContainerItemProxy */ = {\n"
    "\t\t\tisa = PBXContainerItemProxy;\n"
    "\t\t\tcontainerPortal = 62F3DCF12EF205F900C9DAFF /* Project object */;\n"
    "\t\t\tproxyType = 1;\n"
    "\t\t\tremoteGlobalIDString = AA00110000000000000005AA;\n"
    "\t\t\tremoteInfo = AtlasWidgetExtension;\n"
    "\t\t};\n"
    "/* End PBXContainerItemProxy section */",
    c
)

# ── 3. PBXCopyFilesBuildPhase section (insert before PBXFileReference) ───────
c = replace_once(
    "/* Begin PBXFileReference section */",
    "/* Begin PBXCopyFilesBuildPhase section */\n"
    "\t\tAA0011000000000000000AAA /* Embed App Extensions */ = {\n"
    "\t\t\tisa = PBXCopyFilesBuildPhase;\n"
    "\t\t\tbuildActionMask = 2147483647;\n"
    "\t\t\tdstPath = \"\";\n"
    "\t\t\tdstSubfolderSpec = 13;\n"
    "\t\t\tfiles = (\n"
    "\t\t\t\tAA0011000000000000000BAA /* AtlasWidgetExtension.appex in Embed App Extensions */,\n"
    "\t\t\t);\n"
    "\t\t\tname = \"Embed App Extensions\";\n"
    "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
    "\t\t};\n"
    "/* End PBXCopyFilesBuildPhase section */\n"
    "\n"
    "/* Begin PBXFileReference section */",
    c
)

# ── 4. PBXFileReference section ───────────────────────────────────────────────
c = replace_once(
    "/* End PBXFileReference section */",
    "\t\tAA00110000000000000001AA /* AtlasWidgetExtension.appex */ = {isa = PBXFileReference; explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = AtlasWidgetExtension.appex; sourceTree = BUILT_PRODUCTS_DIR; };\n"
    "\t\tAA0011000000000000000EAA /* WorkoutActivityAttributes.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = WorkoutActivityAttributes.swift; path = Atlas/Models/WorkoutActivityAttributes.swift; sourceTree = SOURCE_ROOT; };\n"
    "/* End PBXFileReference section */",
    c
)

# ── 5. PBXFileSystemSynchronizedRootGroup section ────────────────────────────
c = replace_once(
    "/* End PBXFileSystemSynchronizedRootGroup section */",
    "\t\tAA00110000000000000009AA /* AtlasWidgetExtension */ = {\n"
    "\t\t\tisa = PBXFileSystemSynchronizedRootGroup;\n"
    "\t\t\tpath = AtlasWidgetExtension;\n"
    "\t\t\tsourceTree = \"<group>\";\n"
    "\t\t};\n"
    "/* End PBXFileSystemSynchronizedRootGroup section */",
    c
)

# ── 6. PBXFrameworksBuildPhase section ────────────────────────────────────────
c = replace_once(
    "/* End PBXFrameworksBuildPhase section */",
    "\t\tAA00110000000000000003AA /* Frameworks */ = {\n"
    "\t\t\tisa = PBXFrameworksBuildPhase;\n"
    "\t\t\tbuildActionMask = 2147483647;\n"
    "\t\t\tfiles = (\n"
    "\t\t\t);\n"
    "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
    "\t\t};\n"
    "/* End PBXFrameworksBuildPhase section */",
    c
)

# ── 7. PBXGroup — add widget appex to Products ────────────────────────────────
c = replace_once(
    "\t\t\t\t62F3DD142EF205FB00C9DAFF /* AtlasUITests.xctest */,\n"
    "\t\t\t);\n"
    "\t\t\tname = Products;",
    "\t\t\t\t62F3DD142EF205FB00C9DAFF /* AtlasUITests.xctest */,\n"
    "\t\t\t\tAA00110000000000000001AA /* AtlasWidgetExtension.appex */,\n"
    "\t\t\t);\n"
    "\t\t\tname = Products;",
    c
)

# ── 8. PBXGroup — add widget folder to root group ─────────────────────────────
c = replace_once(
    "\t\t\t\t62AAADC02F79219C00F48558 /* Secrets.xcconfig */,\n"
    "\t\t\t);\n"
    "\t\t\tsourceTree = \"<group>\";\n"
    "\t\t};",
    "\t\t\t\tAA00110000000000000009AA /* AtlasWidgetExtension */,\n"
    "\t\t\t\t62AAADC02F79219C00F48558 /* Secrets.xcconfig */,\n"
    "\t\t\t);\n"
    "\t\t\tsourceTree = \"<group>\";\n"
    "\t\t};",
    c
)

# ── 9. Atlas PBXNativeTarget — add embed phase + dependency ──────────────────
c = replace_once(
    "\t\t\tbuildPhases = (\n"
    "\t\t\t\t62F3DCF52EF205F900C9DAFF /* Sources */,\n"
    "\t\t\t\t62F3DCF62EF205F900C9DAFF /* Frameworks */,\n"
    "\t\t\t\t62F3DCF72EF205F900C9DAFF /* Resources */,\n"
    "\t\t\t);\n"
    "\t\t\tbuildRules = (\n"
    "\t\t\t);\n"
    "\t\t\tdependencies = (\n"
    "\t\t\t);",
    "\t\t\tbuildPhases = (\n"
    "\t\t\t\t62F3DCF52EF205F900C9DAFF /* Sources */,\n"
    "\t\t\t\t62F3DCF62EF205F900C9DAFF /* Frameworks */,\n"
    "\t\t\t\t62F3DCF72EF205F900C9DAFF /* Resources */,\n"
    "\t\t\t\tAA0011000000000000000AAA /* Embed App Extensions */,\n"
    "\t\t\t);\n"
    "\t\t\tbuildRules = (\n"
    "\t\t\t);\n"
    "\t\t\tdependencies = (\n"
    "\t\t\t\tAA0011000000000000000CAA /* PBXTargetDependency */,\n"
    "\t\t\t);",
    c
)

# ── 10. PBXNativeTarget section — add widget target ───────────────────────────
c = replace_once(
    "/* End PBXNativeTarget section */",
    "\t\tAA00110000000000000005AA /* AtlasWidgetExtension */ = {\n"
    "\t\t\tisa = PBXNativeTarget;\n"
    "\t\t\tbuildConfigurationList = AA00110000000000000006AA /* Build configuration list for PBXNativeTarget \"AtlasWidgetExtension\" */;\n"
    "\t\t\tbuildPhases = (\n"
    "\t\t\t\tAA00110000000000000002AA /* Sources */,\n"
    "\t\t\t\tAA00110000000000000003AA /* Frameworks */,\n"
    "\t\t\t\tAA00110000000000000004AA /* Resources */,\n"
    "\t\t\t);\n"
    "\t\t\tbuildRules = (\n"
    "\t\t\t);\n"
    "\t\t\tdependencies = (\n"
    "\t\t\t);\n"
    "\t\t\tfileSystemSynchronizedGroups = (\n"
    "\t\t\t\tAA00110000000000000009AA /* AtlasWidgetExtension */,\n"
    "\t\t\t);\n"
    "\t\t\tname = AtlasWidgetExtension;\n"
    "\t\t\tproductName = AtlasWidgetExtension;\n"
    "\t\t\tproductReference = AA00110000000000000001AA /* AtlasWidgetExtension.appex */;\n"
    "\t\t\tproductType = \"com.apple.product-type.app-extension\";\n"
    "\t\t};\n"
    "/* End PBXNativeTarget section */",
    c
)

# ── 11. PBXProject — add to TargetAttributes ──────────────────────────────────
c = replace_once(
    "\t\t\t\tTargetAttributes = {\n"
    "\t\t\t\t\t62F3DCF82EF205F900C9DAFF = {\n"
    "\t\t\t\t\t\tCreatedOnToolsVersion = 26.2;\n"
    "\t\t\t\t\t};",
    "\t\t\t\tTargetAttributes = {\n"
    "\t\t\t\t\tAA00110000000000000005AA = {\n"
    "\t\t\t\t\t\tCreatedOnToolsVersion = 26.2;\n"
    "\t\t\t\t\t};\n"
    "\t\t\t\t\t62F3DCF82EF205F900C9DAFF = {\n"
    "\t\t\t\t\t\tCreatedOnToolsVersion = 26.2;\n"
    "\t\t\t\t\t};",
    c
)

# ── 12. PBXProject — add to targets list ─────────────────────────────────────
c = replace_once(
    "\t\t\ttargets = (\n"
    "\t\t\t\t62F3DCF82EF205F900C9DAFF /* Atlas */,\n"
    "\t\t\t\t62F3DD092EF205FB00C9DAFF /* AtlasTests */,\n"
    "\t\t\t\t62F3DD132EF205FB00C9DAFF /* AtlasUITests */,\n"
    "\t\t\t);",
    "\t\t\ttargets = (\n"
    "\t\t\t\t62F3DCF82EF205F900C9DAFF /* Atlas */,\n"
    "\t\t\t\t62F3DD092EF205FB00C9DAFF /* AtlasTests */,\n"
    "\t\t\t\t62F3DD132EF205FB00C9DAFF /* AtlasUITests */,\n"
    "\t\t\t\tAA00110000000000000005AA /* AtlasWidgetExtension */,\n"
    "\t\t\t);",
    c
)

# ── 13. PBXResourcesBuildPhase section ───────────────────────────────────────
c = replace_once(
    "/* End PBXResourcesBuildPhase section */",
    "\t\tAA00110000000000000004AA /* Resources */ = {\n"
    "\t\t\tisa = PBXResourcesBuildPhase;\n"
    "\t\t\tbuildActionMask = 2147483647;\n"
    "\t\t\tfiles = (\n"
    "\t\t\t);\n"
    "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
    "\t\t};\n"
    "/* End PBXResourcesBuildPhase section */",
    c
)

# ── 14. PBXSourcesBuildPhase section ─────────────────────────────────────────
c = replace_once(
    "/* End PBXSourcesBuildPhase section */",
    "\t\tAA00110000000000000002AA /* Sources */ = {\n"
    "\t\t\tisa = PBXSourcesBuildPhase;\n"
    "\t\t\tbuildActionMask = 2147483647;\n"
    "\t\t\tfiles = (\n"
    "\t\t\t\tAA0011000000000000000FAA /* WorkoutActivityAttributes.swift in Sources */,\n"
    "\t\t\t);\n"
    "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n"
    "\t\t};\n"
    "/* End PBXSourcesBuildPhase section */",
    c
)

# ── 15. PBXTargetDependency section ──────────────────────────────────────────
c = replace_once(
    "/* End PBXTargetDependency section */",
    "\t\tAA0011000000000000000CAA /* PBXTargetDependency */ = {\n"
    "\t\t\tisa = PBXTargetDependency;\n"
    "\t\t\ttarget = AA00110000000000000005AA /* AtlasWidgetExtension */;\n"
    "\t\t\ttargetProxy = AA0011000000000000000DAA /* PBXContainerItemProxy */;\n"
    "\t\t};\n"
    "/* End PBXTargetDependency section */",
    c
)

# ── 16. XCBuildConfiguration section ─────────────────────────────────────────
c = replace_once(
    "/* End XCBuildConfiguration section */",
    "\t\tAA00110000000000000007AA /* Debug */ = {\n"
    "\t\t\tisa = XCBuildConfiguration;\n"
    "\t\t\tbuildSettings = {\n"
    "\t\t\t\tCODE_SIGN_STYLE = Automatic;\n"
    "\t\t\t\tCURRENT_PROJECT_VERSION = 1;\n"
    "\t\t\t\tDEVELOPMENT_TEAM = 29NWGYP6F4;\n"
    "\t\t\t\tEXTENSION_SAFE_API_ONLY = YES;\n"
    "\t\t\t\tGENERATE_INFOPLIST_FILE = YES;\n"
    "\t\t\t\tINFOPLIST_KEY_NSExtension_NSExtensionPointIdentifier = \"com.apple.widgetkit-extension\";\n"
    "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 26.0;\n"
    "\t\t\t\tMARKETING_VERSION = 1.0;\n"
    "\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = \"com.bhagyesh.Atlas.dev.WorkoutWidget\";\n"
    "\t\t\t\tPRODUCT_NAME = \"$(TARGET_NAME)\";\n"
    "\t\t\t\tSKIP_INSTALL = YES;\n"
    "\t\t\t\tSWIFT_APPROACHABLE_CONCURRENCY = YES;\n"
    "\t\t\t\tSWIFT_DEFAULT_ACTOR_ISOLATION = none;\n"
    "\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;\n"
    "\t\t\t\tSWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES;\n"
    "\t\t\t\tSWIFT_VERSION = 5.0;\n"
    "\t\t\t\tTARGETED_DEVICE_FAMILY = \"1,2\";\n"
    "\t\t\t};\n"
    "\t\t\tname = Debug;\n"
    "\t\t};\n"
    "\t\tAA00110000000000000008AA /* Release */ = {\n"
    "\t\t\tisa = XCBuildConfiguration;\n"
    "\t\t\tbuildSettings = {\n"
    "\t\t\t\tCODE_SIGN_STYLE = Automatic;\n"
    "\t\t\t\tCURRENT_PROJECT_VERSION = 1;\n"
    "\t\t\t\tDEVELOPMENT_TEAM = 29NWGYP6F4;\n"
    "\t\t\t\tEXTENSION_SAFE_API_ONLY = YES;\n"
    "\t\t\t\tGENERATE_INFOPLIST_FILE = YES;\n"
    "\t\t\t\tINFOPLIST_KEY_NSExtension_NSExtensionPointIdentifier = \"com.apple.widgetkit-extension\";\n"
    "\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 26.0;\n"
    "\t\t\t\tMARKETING_VERSION = 1.0;\n"
    "\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = \"com.bhagyesh.Atlas.dev.WorkoutWidget\";\n"
    "\t\t\t\tPRODUCT_NAME = \"$(TARGET_NAME)\";\n"
    "\t\t\t\tSKIP_INSTALL = YES;\n"
    "\t\t\t\tSWIFT_APPROACHABLE_CONCURRENCY = YES;\n"
    "\t\t\t\tSWIFT_DEFAULT_ACTOR_ISOLATION = none;\n"
    "\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;\n"
    "\t\t\t\tSWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES;\n"
    "\t\t\t\tSWIFT_VERSION = 5.0;\n"
    "\t\t\t\tTARGETED_DEVICE_FAMILY = \"1,2\";\n"
    "\t\t\t};\n"
    "\t\t\tname = Release;\n"
    "\t\t};\n"
    "/* End XCBuildConfiguration section */",
    c
)

# ── 17. XCConfigurationList section ──────────────────────────────────────────
c = replace_once(
    "/* End XCConfigurationList section */",
    "\t\tAA00110000000000000006AA /* Build configuration list for PBXNativeTarget \"AtlasWidgetExtension\" */ = {\n"
    "\t\t\tisa = XCConfigurationList;\n"
    "\t\t\tbuildConfigurations = (\n"
    "\t\t\t\tAA00110000000000000007AA /* Debug */,\n"
    "\t\t\t\tAA00110000000000000008AA /* Release */,\n"
    "\t\t\t);\n"
    "\t\t\tdefaultConfigurationIsVisible = 0;\n"
    "\t\t\tdefaultConfigurationName = Release;\n"
    "\t\t};\n"
    "/* End XCConfigurationList section */",
    c
)

# ── Verify and write ──────────────────────────────────────────────────────────
assert c != original, "No changes were made to project.pbxproj!"

with open(PROJECT, "w") as f:
    f.write(c)

print("✅ project.pbxproj patched successfully")
