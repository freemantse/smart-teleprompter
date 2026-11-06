#!/usr/bin/env python3
"""Checks the TestFlight packaging that can be checked without a Mac.

Run from the repo root:  python3 scripts/check_release.py
Exits non-zero and lists every problem it finds.
"""
import json
import os
import plistlib
import re
import sys

from PIL import Image

APP = "SmartTeleprompter"
ICONS = os.path.join(APP, "Assets.xcassets", "AppIcon.appiconset")
PROJECT = os.path.join(f"{APP}.xcodeproj", "project.pbxproj")
REQUIRED_SLOTS = {
    ("iphone", "20x20", "2x"), ("iphone", "20x20", "3x"),
    ("iphone", "29x29", "2x"), ("iphone", "29x29", "3x"),
    ("iphone", "40x40", "2x"), ("iphone", "40x40", "3x"),
    ("iphone", "60x60", "2x"), ("iphone", "60x60", "3x"),
    ("ipad", "20x20", "1x"), ("ipad", "20x20", "2x"),
    ("ipad", "29x29", "1x"), ("ipad", "29x29", "2x"),
    ("ipad", "40x40", "1x"), ("ipad", "40x40", "2x"),
    ("ipad", "76x76", "1x"), ("ipad", "76x76", "2x"),
    ("ipad", "83.5x83.5", "2x"),
    ("ios-marketing", "1024x1024", "1x"),
}


def main():
    problems = []

    info = plistlib.load(open(os.path.join(APP, "Info.plist"), "rb"))
    if info.get("CFBundleDisplayName") != "Smart Teleprompter":
        problems.append("Info.plist CFBundleDisplayName is not 'Smart Teleprompter'")
    if info.get("CFBundleName") != "Smart Teleprompter":
        problems.append("Info.plist CFBundleName is not 'Smart Teleprompter'")
    for key in ("NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"):
        if not info.get(key):
            problems.append(f"Info.plist is missing {key}")
    if info.get("ITSAppUsesNonExemptEncryption") is not False:
        problems.append("Info.plist ITSAppUsesNonExemptEncryption must be false")
    # A second window would build a second capture session fighting for the camera and mic.
    if info.get("UIApplicationSceneManifest", {}).get("UIApplicationSupportsMultipleScenes") is not False:
        problems.append("Info.plist UIApplicationSupportsMultipleScenes must be false")
    for key, value in info.items():
        if isinstance(value, str) and "SmartTeleprompter" in value:
            problems.append(f"Info.plist {key} shows 'SmartTeleprompter' to users")
    for key in ("NSLocalNetworkUsageDescription", "NSBonjourServices", "NSBluetoothAlwaysUsageDescription"):
        if key in info:
            problems.append(f"Info.plist still has Multipeer key {key}")

    privacy = plistlib.load(open(os.path.join(APP, "PrivacyInfo.xcprivacy"), "rb"))
    if privacy.get("NSPrivacyTracking") is not False:
        problems.append("PrivacyInfo.xcprivacy must declare NSPrivacyTracking false")
    declared = {t["NSPrivacyAccessedAPIType"] for t in privacy.get("NSPrivacyAccessedAPITypes", [])}
    for needed in ("NSPrivacyAccessedAPICategoryUserDefaults", "NSPrivacyAccessedAPICategorySystemBootTime"):
        if needed not in declared:
            problems.append(f"PrivacyInfo.xcprivacy is missing {needed}")

    contents = json.load(open(os.path.join(ICONS, "Contents.json")))
    slots = set()
    for image in contents["images"]:
        slot = (image["idiom"], image["size"], image["scale"])
        slots.add(slot)
        path = os.path.join(ICONS, image.get("filename", ""))
        if not os.path.isfile(path):
            problems.append(f"AppIcon slot {slot} has no file")
            continue
        points = float(image["size"].split("x")[0])
        pixels = round(points * int(image["scale"].rstrip("x")))
        icon = Image.open(path)
        if icon.size != (pixels, pixels):
            problems.append(f"{path} is {icon.size}, expected {pixels}x{pixels}")
        if icon.mode != "RGB":
            problems.append(f"{path} has mode {icon.mode}; App Store icons must have no alpha")
    for missing in sorted(REQUIRED_SLOTS - slots):
        problems.append(f"AppIcon is missing slot {missing}")

    project = open(PROJECT).read()
    for setting in (
        "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;",
        'INFOPLIST_KEY_CFBundleDisplayName = "Smart Teleprompter";',
        'TARGETED_DEVICE_FAMILY = "1,2";',
        "PRODUCT_BUNDLE_IDENTIFIER = app.smartteleprompter;",
    ):
        if project.count(setting) != 2:
            problems.append(f"project.pbxproj needs '{setting}' in Debug and Release")
    # A generated Info.plist overwrites CFBundleName with PRODUCT_NAME (no space).
    if "GENERATE_INFOPLIST_FILE = YES;" in project:
        problems.append("project.pbxproj must not generate Info.plist; CFBundleName would lose its space")
    if re.search(r"SmartTeleprompter(Pad|Phone)", project):
        problems.append("project.pbxproj still references the Pad/Phone targets")
    if project.count("{") != project.count("}") or project.count("(") != project.count(")"):
        problems.append("project.pbxproj has unbalanced braces or parentheses")
    if "MARKETING_VERSION = 1.0;" not in project:
        problems.append("project.pbxproj has no MARKETING_VERSION")

    export = plistlib.load(open("ExportOptions.plist", "rb"))
    if export.get("destination") != "export":
        problems.append("ExportOptions.plist destination must be 'export' (no upload)")
    if export.get("method") != "app-store-connect":
        problems.append("ExportOptions.plist method must be 'app-store-connect'")

    for root, _, files in os.walk(APP):
        for name in files:
            if name.endswith(".swift"):
                text = open(os.path.join(root, name)).read()
                if "MultipeerConnectivity" in text:
                    problems.append(f"{name} still imports MultipeerConnectivity")
                for literal in re.findall(r'"([^"\\]*)"', text):
                    if "SmartTeleprompter" in literal and not literal.startswith("app."):
                        problems.append(f"{name} shows '{literal}' to users")

    if problems:
        print("\n".join(f"FAIL {p}" for p in problems))
        return 1
    print(f"OK release check: Info.plist, privacy manifest, {len(contents['images'])} icon slots, project settings, export options")
    return 0


if __name__ == "__main__":
    sys.exit(main())
