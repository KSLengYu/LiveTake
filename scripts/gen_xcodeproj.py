#!/usr/bin/env python3
"""Generate LiveTake.xcodeproj with LiveTake (iOS App) and LiveTakeTests (Unit Test Bundle)."""
import os
import plistlib
import uuid

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROJ_DIR = os.path.join(ROOT, "LiveTake.xcodeproj")


def oid(seed: str) -> str:
    return uuid.uuid5(uuid.NAMESPACE_DNS, f"com.kslengyu.livetake.pbxproj.{seed}").hex[:24].upper()


def collect_swift_files(folder: str):
    files = []
    base = os.path.join(ROOT, folder)
    if not os.path.isdir(base):
        return files
    for dirpath, _, filenames in sorted(os.walk(base)):
        for name in sorted(filenames):
            if name.endswith(".swift"):
                full = os.path.join(dirpath, name)
                rel = os.path.relpath(full, ROOT)
                files.append(rel)
    return files


def generate():
    app_swift_files = collect_swift_files("LiveTake")
    test_swift_files = collect_swift_files("LiveTakeTests")

    objects = {}

    # IDs
    project_id = oid("project")
    main_group_id = oid("group:main")
    app_group_id = oid("group:LiveTake")
    tests_group_id = oid("group:LiveTakeTests")
    products_group_id = oid("group:Products")

    app_target_id = oid("target:LiveTake")
    tests_target_id = oid("target:LiveTakeTests")

    app_product_id = oid("product:LiveTake.app")
    tests_product_id = oid("product:LiveTakeTests.xctest")

    app_sources_phase_id = oid("phase:app:sources")
    app_resources_phase_id = oid("phase:app:resources")
    app_frameworks_phase_id = oid("phase:app:frameworks")

    tests_sources_phase_id = oid("phase:tests:sources")
    tests_frameworks_phase_id = oid("phase:tests:frameworks")
    tests_dependency_id = oid("dep:tests->app")
    tests_proxy_id = oid("proxy:app")

    proj_cfg_list_id = oid("cfglist:project")
    app_cfg_list_id = oid("cfglist:app")
    tests_cfg_list_id = oid("cfglist:tests")

    # File references and build files
    app_group_children = []
    app_source_build_files = []

    for rel in app_swift_files:
        fref_id = oid(f"fileref:{rel}")
        bfile_id = oid(f"buildfile:{rel}")
        objects[fref_id] = {
            "isa": "PBXFileReference",
            "lastKnownFileType": "sourcecode.swift",
            "name": os.path.basename(rel),
            "path": rel,
            "sourceTree": "<group>",
        }
        objects[bfile_id] = {
            "isa": "PBXBuildFile",
            "fileRef": fref_id,
        }
        app_group_children.append(fref_id)
        app_source_build_files.append(bfile_id)

    # Info.plist (not in resources build phase)
    info_plist_ref = oid("fileref:LiveTake/Info.plist")
    objects[info_plist_ref] = {
        "isa": "PBXFileReference",
        "lastKnownFileType": "text.plist.xml",
        "name": "Info.plist",
        "path": "LiveTake/Info.plist",
        "sourceTree": "<group>",
    }
    app_group_children.append(info_plist_ref)

    # Assets.xcassets
    assets_ref = oid("fileref:LiveTake/Assets.xcassets")
    assets_bfile = oid("buildfile:LiveTake/Assets.xcassets")
    objects[assets_ref] = {
        "isa": "PBXFileReference",
        "lastKnownFileType": "folder.assetcatalog",
        "name": "Assets.xcassets",
        "path": "LiveTake/Assets.xcassets",
        "sourceTree": "<group>",
    }
    objects[assets_bfile] = {
        "isa": "PBXBuildFile",
        "fileRef": assets_ref,
    }
    app_group_children.append(assets_ref)

    # Test files
    tests_group_children = []
    tests_source_build_files = []
    for rel in test_swift_files:
        fref_id = oid(f"fileref:{rel}")
        bfile_id = oid(f"buildfile:{rel}")
        objects[fref_id] = {
            "isa": "PBXFileReference",
            "lastKnownFileType": "sourcecode.swift",
            "name": os.path.basename(rel),
            "path": rel,
            "sourceTree": "<group>",
        }
        objects[bfile_id] = {
            "isa": "PBXBuildFile",
            "fileRef": fref_id,
        }
        tests_group_children.append(fref_id)
        tests_source_build_files.append(bfile_id)

    # Products
    objects[app_product_id] = {
        "isa": "PBXFileReference",
        "explicitFileType": "wrapper.application",
        "includeInIndex": "0",
        "path": "LiveTake.app",
        "sourceTree": "BUILT_PRODUCTS_DIR",
    }
    objects[tests_product_id] = {
        "isa": "PBXFileReference",
        "explicitFileType": "wrapper.cfbundle",
        "includeInIndex": "0",
        "path": "LiveTakeTests.xctest",
        "sourceTree": "BUILT_PRODUCTS_DIR",
    }

    # Groups
    objects[main_group_id] = {
        "isa": "PBXGroup",
        "children": [app_group_id, tests_group_id, products_group_id],
        "sourceTree": "<group>",
    }
    objects[app_group_id] = {
        "isa": "PBXGroup",
        "children": app_group_children,
        "name": "LiveTake",
        "sourceTree": "<group>",
    }
    objects[tests_group_id] = {
        "isa": "PBXGroup",
        "children": tests_group_children,
        "name": "LiveTakeTests",
        "sourceTree": "<group>",
    }
    objects[products_group_id] = {
        "isa": "PBXGroup",
        "children": [app_product_id, tests_product_id],
        "name": "Products",
        "sourceTree": "<group>",
    }

    # Build phases
    objects[app_sources_phase_id] = {
        "isa": "PBXSourcesBuildPhase",
        "buildActionMask": "2147483647",
        "files": app_source_build_files,
        "runOnlyForDeploymentPostprocessing": "0",
    }
    objects[app_resources_phase_id] = {
        "isa": "PBXResourcesBuildPhase",
        "buildActionMask": "2147483647",
        "files": [assets_bfile],
        "runOnlyForDeploymentPostprocessing": "0",
    }
    objects[app_frameworks_phase_id] = {
        "isa": "PBXFrameworksBuildPhase",
        "buildActionMask": "2147483647",
        "files": [],
        "runOnlyForDeploymentPostprocessing": "0",
    }

    objects[tests_sources_phase_id] = {
        "isa": "PBXSourcesBuildPhase",
        "buildActionMask": "2147483647",
        "files": tests_source_build_files,
        "runOnlyForDeploymentPostprocessing": "0",
    }
    objects[tests_frameworks_phase_id] = {
        "isa": "PBXFrameworksBuildPhase",
        "buildActionMask": "2147483647",
        "files": [],
        "runOnlyForDeploymentPostprocessing": "0",
    }

    # Container proxy & dependency
    objects[tests_proxy_id] = {
        "isa": "PBXContainerItemProxy",
        "containerPortal": project_id,
        "proxyType": "1",
        "remoteGlobalIDString": app_target_id,
        "remoteInfo": "LiveTake",
    }
    objects[tests_dependency_id] = {
        "isa": "PBXTargetDependency",
        "target": app_target_id,
        "targetProxy": tests_proxy_id,
    }

    # Targets
    objects[app_target_id] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": app_cfg_list_id,
        "buildPhases": [app_sources_phase_id, app_resources_phase_id, app_frameworks_phase_id],
        "buildRules": [],
        "dependencies": [],
        "name": "LiveTake",
        "productName": "LiveTake",
        "productReference": app_product_id,
        "productType": "com.apple.product-type.application",
    }
    objects[tests_target_id] = {
        "isa": "PBXNativeTarget",
        "buildConfigurationList": tests_cfg_list_id,
        "buildPhases": [tests_sources_phase_id, tests_frameworks_phase_id],
        "buildRules": [],
        "dependencies": [tests_dependency_id],
        "name": "LiveTakeTests",
        "productName": "LiveTakeTests",
        "productReference": tests_product_id,
        "productType": "com.apple.product-type.bundle.unit-test",
    }

    # Build configurations
    def make_cfg(name, settings):
        cid = oid(f"cfg:{name}")
        objects[cid] = {
            "isa": "XCBuildConfiguration",
            "buildSettings": settings,
            "name": name.split(":")[-1],
        }
        return cid

    proj_common = {
        "ALWAYS_SEARCH_USER_PATHS": "NO",
        "CLANG_ENABLE_MODULES": "YES",
        "CLANG_ENABLE_OBJC_ARC": "YES",
        "COPY_PHASE_STRIP": "NO",
        "ENABLE_STRICT_OBJC_MSGSEND": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
        "SDKROOT": "iphoneos",
        "SWIFT_VERSION": "5.0",
        "TARGETED_DEVICE_FAMILY": "1,2",
    }
    proj_debug = make_cfg("proj:Debug", {**proj_common, "DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES", "GCC_OPTIMIZATION_LEVEL": "0", "SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG"})
    proj_release = make_cfg("proj:Release", {**proj_common, "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "ENABLE_NS_ASSERTIONS": "NO", "SWIFT_COMPILATION_MODE": "wholemodule", "VALIDATE_PRODUCT": "YES"})

    app_common = {
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
        "CODE_SIGN_STYLE": "Automatic",
        "CURRENT_PROJECT_VERSION": "2",
        "GENERATE_INFOPLIST_FILE": "NO",
        "INFOPLIST_FILE": "LiveTake/Info.plist",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
        "MARKETING_VERSION": "1.1.0",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.KSLengYu.LiveTake",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "SWIFT_EMIT_LOC_STRINGS": "NO",
    }
    app_debug = make_cfg("app:Debug", app_common)
    app_release = make_cfg("app:Release", app_common)

    tests_common = {
        "BUNDLE_LOADER": "$(TEST_HOST)",
        "CODE_SIGN_STYLE": "Automatic",
        "GENERATE_INFOPLIST_FILE": "YES",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
        "PRODUCT_BUNDLE_IDENTIFIER": "com.KSLengYu.LiveTake.tests",
        "PRODUCT_NAME": "$(TARGET_NAME)",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/LiveTake.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/LiveTake",
    }
    tests_debug = make_cfg("tests:Debug", tests_common)
    tests_release = make_cfg("tests:Release", tests_common)

    objects[proj_cfg_list_id] = {
        "isa": "XCConfigurationList",
        "buildConfigurations": [proj_debug, proj_release],
        "defaultConfigurationIsVisible": "0",
        "defaultConfigurationName": "Release",
    }
    objects[app_cfg_list_id] = {
        "isa": "XCConfigurationList",
        "buildConfigurations": [app_debug, app_release],
        "defaultConfigurationIsVisible": "0",
        "defaultConfigurationName": "Release",
    }
    objects[tests_cfg_list_id] = {
        "isa": "XCConfigurationList",
        "buildConfigurations": [tests_debug, tests_release],
        "defaultConfigurationIsVisible": "0",
        "defaultConfigurationName": "Release",
    }

    objects[project_id] = {
        "isa": "PBXProject",
        "attributes": {
            "BuildIndependentTargetsInParallel": "1",
            "LastSwiftUpdateCheck": "1600",
            "LastUpgradeCheck": "1600",
            "TargetAttributes": {
                app_target_id: {"CreatedOnToolsVersion": "16.0"},
                tests_target_id: {"CreatedOnToolsVersion": "16.0", "TestTargetID": app_target_id},
            },
        },
        "buildConfigurationList": proj_cfg_list_id,
        "compatibilityVersion": "Xcode 14.0",
        "developmentRegion": "zh_CN",
        "hasScannedForEncodings": "0",
        "knownRegions": ["en", "zh_CN", "Base"],
        "mainGroup": main_group_id,
        "productRefGroup": products_group_id,
        "projectDirPath": "",
        "projectRoot": "",
        "targets": [app_target_id, tests_target_id],
    }

    pbxproj = {
        "archiveVersion": "1",
        "classes": {},
        "objectVersion": "56",
        "objects": objects,
        "rootObject": project_id,
    }

    os.makedirs(PROJ_DIR, exist_ok=True)
    pbxproj_path = os.path.join(PROJ_DIR, "project.pbxproj")
    with open(pbxproj_path, "wb") as f:
        plistlib.dump(pbxproj, f, fmt=plistlib.FMT_XML)

    # Shared xcscheme
    schemes_dir = os.path.join(PROJ_DIR, "xcshareddata", "xcschemes")
    os.makedirs(schemes_dir, exist_ok=True)
    scheme_xml = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "LiveTake.app"
               BlueprintName = "LiveTake"
               ReferencedContainer = "container:LiveTake.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{tests_target_id}"
               BuildableName = "LiveTakeTests.xctest"
               BlueprintName = "LiveTakeTests"
               ReferencedContainer = "container:LiveTake.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "LiveTake.app"
            BlueprintName = "LiveTake"
            ReferencedContainer = "container:LiveTake.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "LiveTake.app"
            BlueprintName = "LiveTake"
            ReferencedContainer = "container:LiveTake.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    with open(os.path.join(schemes_dir, "LiveTake.xcscheme"), "w", encoding="utf-8") as f:
        f.write(scheme_xml)

    print(f"Generated {pbxproj_path} ({len(app_swift_files)} app files, {len(test_swift_files)} test files)")


if __name__ == "__main__":
    generate()
