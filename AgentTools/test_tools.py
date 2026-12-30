#!/usr/bin/python3 -I
"""Offline checks for the maintenance workflow, including actual Git hooks in a disposable repo."""
import contextlib
import io
import json
import os
import plistlib
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock
import uuid
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from checks import available, results, selected
from instruments import readable, record
from layout import misplaced, order_problems
from policy import APP_COPYRIGHT, FIXTURE_PAIR, check_bridge, check_pair, plain, privacy, scope, static_checks
from project import alone, build, clean, fingerprint, save
from store import inspect, leftovers, private_names

cli = runpy.run_path(str(HERE / "plume"))


class Rules(unittest.TestCase):
    def test_run_debugs_plume_without_following_engine_exec(self):
        scheme = HERE.parent / "Plume.xcodeproj/xcshareddata/xcschemes/Plume.xcscheme"
        launch = ET.parse(scheme).find("LaunchAction")
        self.assertIsNotNone(launch)
        self.assertEqual(launch.get("selectedDebuggerIdentifier"), "Xcode.DebuggerFoundation.Debugger.LLDB")
        self.assertEqual(launch.get("debugXPCServices"), "NO")

    def test_native_build_rejects_packages(self):
        with tempfile.TemporaryDirectory() as tmp, mock.patch("project.run") as run:
            src = Path(tmp)
            project = src / "Plume.xcodeproj"
            project.mkdir()
            config = project / "project.xcproj"
            for key in ("packages", "package-product-members"):
                config.write_text('{"' + key + '" : []}')
                with self.assertRaisesRegex(ValueError, "Swift package"):
                    build(src, src, src / "test.log", "test")
            config.write_text("{}")
            lock = project / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
            for path in (lock, src / "PackageBuild.xcconfig"):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.touch()
                with self.assertRaisesRegex(ValueError, "Swift package"):
                    build(src, src, src / "test.log", "test")
                path.unlink()
            run.assert_not_called()
            build(src, src, src / "test.log", "test")
            args = run.call_args.args[0]
            self.assertEqual(args[args.index("-destination") + 1], "platform=macOS,arch=arm64e")
            self.assertIn("PLUME_BUNDLE_SUFFIX=.maintenance.debug", args)

    def test_markdown_urls(self):
        resolve = cli["apple_url"]
        url = "https://developer.apple.com/documentation/swiftui.md"
        for item in ("swiftui", "swiftui.md", "documentation/swiftui/", url, url[:-3]):
            self.assertEqual(resolve(item), url)
        self.assertEqual(resolve("design/human-interface-guidelines/accessibility"),
                         "https://developer.apple.com/design/human-interface-guidelines/accessibility.md")
        for bad in ("../file", "https://example.org/documentation/swiftui", "file:///private",
                    "https://developer.apple.com.example.org/", "swiftui?data", "--output /file"):
            self.assertRaises(ValueError, resolve, bad)

    def test_nested_apple_links(self):
        method = "/documentation/SwiftUI/View/defaultFocus(_:_:priority:)"
        doc = "doc://com.apple.documentation/design/Human-Interface-Guidelines/focus-and-selection"
        text = f"[symbol]({method})\n<{doc}>\n[again]({method}#discussion)\n![Ignore](/documentation/images/s.png)"
        self.assertEqual(list(cli["apple_links"](text)), [
            (1, "https://developer.apple.com" + method + ".md"),
            (2, "https://developer.apple.com/design/human-interface-guidelines/focus-and-selection.md")])
        self.assertEqual(cli["apple_url"](f"<{doc}>"), cli["apple_url"](doc))
        self.assertEqual(cli["apple_url"](method + "#discussion"), cli["apple_url"](method))

    def test_image_service_only_permits_the_decoder(self):
        self.assertIsNone(misplaced(HERE.parent, "PlumeImageService/Decoder.swift"))
        for name in ("PlumeImageService/Other.swift", "PlumeImageService/Nested/Decoder.swift",
                     "PlumeImageService/decoder.swift", "Other/Decoder.swift"):
            with self.subTest(path=name):
                self.assertIsNotNone(misplaced(HERE.parent, name))

    def test_lab_layout_only_permits_offline_previews(self):
        for name in ("Lab/LabApp.swift", "Lab/LabView.swift", "Lab/Shelf/ShelfView.swift",
                     "Lab/Surfaces/SurfaceOption.swift", "Plume/App/PlumeApp.swift"):
            with self.subTest(path=name):
                self.assertIsNone(misplaced(HERE.parent, name))
        for name in ("Lab/Scratch.swift", "Lab/Extensions/Remote.swift", "Lab/Shelf/Nested/View.swift",
                     "Lab/Surfaces/Network.mm", "Other/Tool.swift"):
            with self.subTest(path=name):
                self.assertIsNotNone(misplaced(HERE.parent, name))

    def test_lab_follows_the_same_view_rules_as_plume(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            file = "Lab/Shelf/Example.swift"
            (folder / file).parent.mkdir(parents=True)
            (folder / file).write_text("struct Example: View {}\nstruct Extra: View {}")
            self.assertTrue(order_problems(folder, [file]))
            (folder / file).write_text("struct Example: View {}")
            self.assertFalse(order_problems(folder, [file]))

    def test_lab_has_no_network_entitlements(self):
        permissions = plistlib.loads((HERE.parent / "Lab/Lab.entitlements").read_bytes())
        self.assertIs(permissions["com.apple.security.app-sandbox"], True)
        self.assertFalse(any(k.startswith("com.apple.security.network.") for k in permissions))

    def test_touch_folders_hold_only_the_touch_interface(self):
        for name in ("Plume/App/Touch/Stage.swift", "Plume/App/Touch/Bar/BarGeometry.swift",
                     "Plume/General Views/Touch/Dial.swift", "PlumeImageHelper/ImageHelperExtension.swift",
                     "PlumeImageService/Service.swift", "PlumeTests/App/Touch/StageTests.swift",
                     "PlumeTests/Downloads/Touch/FilesFolderTests.swift", "PlumeUITests/Touch/TouchBarUITests.swift",
                     "PlumeUITests/AppUITests.swift"):
            with self.subTest(path=name):
                self.assertIsNone(misplaced(HERE.parent, name))
        for name in ("Plume/App/Extra/Stage.swift", "Plume/App/Touch/Bar/Deep/Drop.swift",
                     "Plume/General Views/Touch/Deep/Dial.swift", "PlumeImageHelper/Other.swift",
                     "PlumeUITests/Touch/TabsUITests.swift", "PlumeUITests/Touch/Bar/TouchBarUITests.swift",
                     "PlumeUITests/Tabs/TabsUITests.swift", "PlumeTests/Elsewhere/Touch/StageTests.swift"):
            with self.subTest(path=name):
                self.assertIsNotNone(misplaced(HERE.parent, name))
        with tempfile.TemporaryDirectory() as tmp:
            file = "Plume/App/Touch/Bar/Drop.swift"
            (Path(tmp) / file).parent.mkdir(parents=True)
            (Path(tmp) / file).write_text("struct Drop: View {}\nstruct Extra: View {}")
            self.assertTrue(order_problems(Path(tmp), [file]))

    def test_store_names_every_trace_of_the_direct_download(self):
        private = private_names(HERE.parent)
        self.assertGreater(len(private), 3)
        for word in ("Chromium Embedded Framework", "PlumeEngine", "/libcef.dylib", "cef_initialize",
                     "https://safebrowsing.googleapis.com/v5", "BrowserUpdates", "UpdateFolder", "appcast.xml",
                     "KeychainProxyCredentials", "LocalProxyStore", "https://api.github.com/repos",
                     "io.modelcontextprotocol/clientInfo", "AssistantProtocol",
                     sorted(private)[0], sorted(private)[0] + ":"):
            with self.subTest(word=word):
                self.assertTrue(leftovers(["Plume", word], private))
        self.assertFalse(leftovers(["Plume", "WKWebView", "Your saved proxy rules", "Reload"], private))

    def store_app(self, root, mobile, change=lambda files, answers: None):
        """A made-up app with every expected part. `change` breaks one of them."""
        host = "org.example.Plume"
        info = {"CFBundleExecutable": "Plume", "CFBundleShortVersionString": "0.0.1", "CFBundleVersion": "4",
                "CFBundleIdentifier": host}
        part = {**info, "CFBundleExecutable": "Pictures", "CFBundleIdentifier": host + ".Images"}
        manifest = {"NSPrivacyTracking": False, "NSPrivacyTrackingDomains": [], "NSPrivacyCollectedDataTypes": [],
                    "NSPrivacyAccessedAPITypes": [
                        {"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
                         "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]}]}
        program = b"\xcf\xfa\xed\xfe"
        if mobile:
            info["MinimumOSVersion"] = part["MinimumOSVersion"] = "27.0"
            part.update(CFBundleDisplayName="Plume Images",
                        EXAppExtensionAttributes={"EXExtensionPointIdentifier": host + ".images"})
            helper = "Extensions/PlumeImageHelper.appex/"
            files = {"Info.plist": info, "Plume": program, "PrivacyInfo.xcprivacy": manifest,
                     "Extensions/Plume.appexpt": {host + ".images": {"EXRequiresEnhancedSecurity": True}, "EXVersion": 2},
                     helper + "Info.plist": part, helper + "Pictures": program}
        else:
            info["LSMinimumSystemVersion"] = part["LSMinimumSystemVersion"] = "26.0"
            part["XPCService"] = {"ServiceType": "Application"}
            helper = "Contents/XPCServices/PlumeImages.xpc/Contents/"
            files = {"Contents/Info.plist": info, "Contents/MacOS/Plume": program,
                     "Contents/Resources/PrivacyInfo.xcprivacy": manifest,
                     helper + "Info.plist": part, helper + "MacOS/Pictures": program}
        answers = {name: {"strings": "Plume", "otool": "/System/Library/Frameworks/WebKit.framework/WebKit",
                          "lipo": "arm64", "nm": "                 U _OBJC_CLASS_$_NSUserDefaults" if name == "Plume" else ""}
                   for name in ("Plume", "Pictures")}
        change(files, answers)
        for name, data in files.items():
            path = root / "Plume.app" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data if isinstance(data, bytes) else plistlib.dumps(data))
        with mock.patch("store.tool", side_effect=lambda kind, *args: answers[Path(args[-1]).name][kind]):
            inspect(root / "Plume.app", {"_private", "_setOne:two"})

    def test_store_accepts_only_the_expected_parts(self):
        def entry(files, suffix):
            return next(name for name in files if name.endswith(suffix))

        def edit(suffix, **values):
            def change(files, _):
                data = files[entry(files, suffix)]
                for key, value in values.items():
                    data[key] = value
                    if value is None:
                        del data[key]
            return change

        def add(name, data=b"\xcf\xfa\xed\xfe"):
            return lambda files, _: files.update({name if "Info.plist" in files else "Contents/" + name: data})

        def lose(suffix):
            return lambda files, _: files.pop(entry(files, suffix))

        def put(suffix, data):
            return lambda files, _: files.update({entry(files, suffix): data})

        def say(program, **words):
            return lambda _, answers: answers[program].update(words)

        manifest = "PrivacyInfo.xcprivacy"
        category = "NSPrivacyAccessedAPICategoryUserDefaults"
        broken = {
            "private switch": say("Plume", strings="_private"),
            "private switch with several parts": say("Plume", strings="_setOne:two:"),
            "Chromium": say("Plume", strings="Chromium Embedded"),
            "assistant": say("Plume", strings="io.modelcontextprotocol/serverInfo"),
            "helper with Chromium": say("Pictures", strings="Chromium Embedded"),
            "private framework": say("Plume", otool="/System/Library/PrivateFrameworks/Secret.framework/Secret"),
            "helper with a private framework": say("Pictures", otool="/System/Library/PrivateFrameworks/S.framework/S"),
            "Intel": say("Plume", lipo="arm64 x86_64"), "no program for this Mac": say("Pictures", lipo=""),
            "undeclared boot time": say("Plume", nm=" U _mach_absolute_time"),
            "undeclared disk space": say("Plume", nm=" U _statfs"),
            "undeclared use in the helper": say("Pictures", nm=" U _OBJC_CLASS_$_NSUserDefaults"),
            "no manifest": lose(manifest), "empty manifest": put(manifest, b""), "bare manifest": put(manifest, {}),
            "manifest in another folder": lambda files, _: files.update({"Other/PrivacyInfo.xcprivacy": files.pop(entry(files, manifest))}),
            "tracking": edit(manifest, NSPrivacyTracking=True),
            "no reason": edit(manifest, NSPrivacyAccessedAPITypes=[
                {"NSPrivacyAccessedAPIType": category, "NSPrivacyAccessedAPITypeReasons": []}]),
            "invented reason": edit(manifest, NSPrivacyAccessedAPITypes=[
                {"NSPrivacyAccessedAPIType": category, "NSPrivacyAccessedAPITypeReasons": ["because"]}]),
            "framework": add("Frameworks/Extra.framework/Extra"), "loose library": add("Extra.dylib"),
            "second helper": add("Extensions/Other.appex/Info.plist", {"CFBundleIdentifier": "org.example.Other"}),
            "fourth number": edit("Info.plist", CFBundleShortVersionString="0.0.1.3"),
            "release number": edit("Info.plist", PlumeRelease="0.0.1.3"),
            "no program": lose("Plume"), "no helper program": lose("Pictures"),
        }
        helper = {
            True: {"foreign helper": edit(".appex/Info.plist", CFBundleIdentifier="org.example.Other.Images"),
                   "helper without a name": edit(".appex/Info.plist", CFBundleDisplayName=None),
                   "other version": edit(".appex/Info.plist", CFBundleVersion="3"),
                   "older system": edit(".appex/Info.plist", MinimumOSVersion="26.0"),
                   "other point": edit(".appex/Info.plist", EXAppExtensionAttributes={"EXExtensionPointIdentifier": "x"}),
                   "no protection": put(".appexpt", {"org.example.Plume.images": {"EXRequiresEnhancedSecurity": False}}),
                   "no point": put(".appexpt", {"EXVersion": 2}), "list instead of points": put(".appexpt", [1]),
                   "second point": edit(".appexpt", extra={"EXRequiresEnhancedSecurity": True}),
                   "no helper": lambda files, _: [files.pop(n) for n in list(files) if ".appex/" in n]},
            False: {"foreign helper": edit(".xpc/Contents/Info.plist", CFBundleIdentifier="org.example.Other.Images"),
                    "other version": edit(".xpc/Contents/Info.plist", CFBundleShortVersionString="0.0.2"),
                    "older system": edit(".xpc/Contents/Info.plist", LSMinimumSystemVersion="15.0"),
                    "shared service": edit(".xpc/Contents/Info.plist", XPCService={"ServiceType": "User"}),
                    "no helper": lambda files, _: [files.pop(n) for n in list(files) if ".xpc/" in n]},
        }
        for mobile in (False, True):
            fine = {"one architecture": lambda *_: None, "both architectures": say("Plume", lipo="arm64 arm64e")}
            for name, change in fine.items():
                with self.subTest(mobile=mobile, fine=name), tempfile.TemporaryDirectory() as tmp:
                    self.store_app(Path(tmp), mobile, change)
            for name, change in {**broken, **helper[mobile]}.items():
                with self.subTest(mobile=mobile, broken=name), tempfile.TemporaryDirectory() as tmp:
                    self.assertRaises(ValueError, self.store_app, Path(tmp), mobile, change)

    def test_store_apps_are_built_for_changes_to_the_app_only(self):
        import checks
        for name, builds in (("Plume/Tabs/Models/TabsModel.swift", True), ("AgentTools/README.md", False),
                             ("SECURITY.md", False), (".github/workflows/chromium.yml", False)):
            with self.subTest(path=name), tempfile.TemporaryDirectory() as tmp, \
                    mock.patch.multiple(checks, identity=lambda: {"tree": "t"}, changed=lambda: [name],
                                        static_checks=mock.DEFAULT, build=mock.DEFAULT, run=mock.DEFAULT,
                                        retain=lambda *_: 1, clean=lambda _: None, check_store=mock.DEFAULT,
                                        snapshot=lambda _: contextlib.nullcontext(Path(tmp) / "source"),
                                        subprocess=mock.DEFAULT) as fake, \
                    contextlib.redirect_stdout(io.StringIO()):
                for product in ("Plume Debug", "Plume Engine"):
                    archive = Path(tmp) / "derived/Build/Products/Debug" / (product + ".doccarchive")
                    archive.mkdir(parents=True)
                    (archive / "metadata.json").touch()
                checks.check(Path(tmp), ["One", "Two"] if builds else [], [])
                self.assertEqual(fake["check_store"].called, builds)

    def test_entitlement_files_with_an_ability_match_the_ones_without(self):
        browser = "com.apple.developer.web-browser"
        links = "com.apple.developer.associated-domains.applinks.read-write"
        for name, twin, key in (("PlumeMobile", "PlumeBrowserMobile", browser),
                                ("PlumeCloudMobile", "PlumeCloudBrowserMobile", browser),
                                ("Plume", "PlumeLinks", links), ("PlumeCloud", "PlumeCloudLinks", links)):
            with self.subTest(file=twin):
                plain, able = (plistlib.loads((HERE.parent / f"Plume/{n}.entitlements").read_bytes())
                               for n in (name, twin))
                self.assertNotIn(key, plain)
                self.assertEqual(able, {**plain, key: True})

    def test_only_iphone_and_ipad_may_leave_out_the_sandbox_key(self):
        hardened, sandbox = "com.apple.security.hardened-process", "com.apple.security.app-sandbox"
        for name, rights, passes in (("PlumeMobile", {hardened: True}, True), ("PlumeMobile", {}, False),
                                     ("Plume", {hardened: True}, False),
                                     ("Plume", {hardened: True, sandbox: True}, True)):
            with self.subTest(file=name, rights=rights), tempfile.TemporaryDirectory() as tmp, \
                    mock.patch("policy.validate_layout"):
                src = Path(tmp)
                (src / "Plume").mkdir()
                shutil.copy(HERE.parent / "Plume.xcconfig", src)
                (src / f"Plume/{name}.entitlements").write_bytes(plistlib.dumps(rights))
                if passes:
                    static_checks(src, [])
                else:
                    self.assertRaises(ValueError, static_checks, src, [])

    def test_risk(self):
        for name in ["Plume/Tabs/Models/Data/Tab.swift", "Plume.xcconfig", "Plume/App/MainWindow.swift",
                     "Lab/Lab.swift", "Plume/Resources/Localizable.xcstrings", "new-path"]:
            self.assertTrue(scope([name])["runtime"])
        for name in ["README.md", "Plume/Documentation.docc/Essentials/Look.md", "AgentTools/plume"]:
            self.assertFalse(scope([name])["runtime"])
        impact = scope(["Plume/App/MainWindow.swift"])
        self.assertRaises(ValueError, selected, [], [], impact)
        self.assertRaises(ValueError, selected, ["One", "Two"], [], impact)
        self.assertRaises(ValueError, selected, ["One"], ["Screen"], impact)
        self.assertIn("PlumeTests/ProtectionTests", selected(["One", "Two"], ["Screen"], impact)[0])

    def test_every_path_asks_the_build_that_owns_it(self):
        """One path each: what it needs, and what it must not need."""
        everything = {"runtime", "docs", "ui", "sensitive", "native", "shipping", "lab", "touch_ui", "touch", "tests", "tools"}
        for path, needs in {
            "Plume/Tabs/Models/TabsModel.swift": {"runtime", "docs", "tests"},
            "Plume/Tabs/Views/TabRow.swift": {"runtime", "docs", "tests", "ui"},
            "Plume/App/MainWindow.swift": {"runtime", "docs", "tests", "ui", "sensitive"},
            "Plume/App/Touch/Bar/Stage+Strip.swift": {"runtime", "docs", "touch", "touch_ui"},
            "Plume/General Views/Touch/Dial.swift": {"runtime", "docs", "touch", "touch_ui"},
            "Plume/Utilities/Engine/Touch/TouchDocument.swift": {"runtime", "docs", "touch"},
            "Plume/PlumeMobile.entitlements": {"runtime", "docs", "touch"},
            "PlumeStore.xcconfig": {"runtime", "docs", "touch"},
            "PlumeImageHelper/ImageHelperExtension.swift": {"runtime", "docs", "touch"},
            "PlumeTests/App/Touch/StageTests.swift": {"touch"},
            "PlumeUITests/Touch/TouchBarUITests.swift": {"touch_ui"},
            "PlumeTests/Tabs/TabsTests.swift": {"tests"}, "PlumeUITests/TabsUITests.swift": {"ui"},
            "Lab/Shelf/ShelfRow.swift": {"runtime", "docs", "lab"},
            "PlumeEngine/Engine.mm": {"runtime", "docs", "tests", "sensitive", "native"},
            "PlumeEngineHelper/main.mm": {"runtime", "docs", "tests", "sensitive", "native"},
            "CEF/include/cef_app.h": {"runtime", "docs", "tests", "sensitive", "native"},
            "PlumeImageService/Decoder.swift": {"runtime", "docs", "tests", "sensitive"},
            "PlumeEngine/PlumeEngine.docc/PlumeEngine.md": {"docs"}, "SECURITY.md": set(), "CHANGELOG.md": set(),
            ".github/workflows/chromium.yml": {"tools"}, "AgentTools/policy.py": {"tools"},
            "AgentTools/ReleaseSigner": {"tools", "tests", "shipping"},
            "AgentTools/label_icon.py": {"tools", "tests", "shipping"},
        }.items():
            with self.subTest(path=path):
                impact = scope([path])
                self.assertEqual(set(impact), everything)
                self.assertEqual({key for key, value in impact.items() if value}, needs)
        together = scope(["Plume/App/Touch/Stage.swift", "PlumeEngine/Engine.mm", "SECURITY.md"])
        self.assertTrue(all(together[key] for key in ("runtime", "touch", "touch_ui", "tests", "native", "sensitive")))

    def test_results_come_from_the_scheme_that_builds_the_change(self):
        touch = scope(["Plume/App/Touch/Stage.swift"])
        self.assertRaises(ValueError, selected, ["One"], ["Screen"], touch)
        self.assertRaises(ValueError, selected, [], [], touch, ["StageTests"], [], "iPhone Air")
        self.assertRaises(ValueError, selected, [], [], touch, ["StageTests"], ["TabsUITests"], "iPhone Air")
        self.assertRaises(ValueError, selected, [], [], touch, ["StageTests"], ["TouchBarUITests"])
        self.assertRaises(ValueError, selected, [], [], touch, ["StageTests"], ["TouchBarUITests"], "a,OS=1")
        self.assertEqual(selected([], [], touch, ["StageTests"], ["TouchBarUITests"], "iPhone Air"),
                         ([], ["PlumeStoreTests/StageTests", "PlumeStoreUITests/TouchBarUITests"]))
        engine, _ = selected(["One", "Two"], [], scope(["PlumeEngine/Engine.mm"]))
        self.assertLessEqual({"PlumeTests/ChromiumTests", "PlumeTests/ProtectionTests"}, set(engine))
        self.assertIn("PlumeTests/UpdateTests", selected(["One"], [], scope(["AgentTools/ReleaseSigner"]))[0])
        self.assertEqual(selected([], [], scope(["Lab/Shelf/ShelfRow.swift", "SECURITY.md"])), ([], []))

    def test_every_offline_suite_runs_here_and_on_the_runner(self):
        names = {path.name for path in HERE.glob("test_*.py")} - {"test_tools.py", "test_release_signer.py"}
        workflow = (HERE.parent / ".github/workflows/chromium.yml").read_text()
        self.assertEqual({name for name in names if "AgentTools/" + name not in workflow}, set())

    def test_a_warning_fails_whichever_phase_it_came_from(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "test.log"
            log.write_text("Compiling\nld: linked\n")
            clean(log)
            for line in ("ld: warning: old library", "warning: script", "/a.swift:3:1: warning: unused"):
                log.write_text("Compiling\n" + line + "\n")
                self.assertRaises(ValueError, clean, log)

    def test_only_the_paired_clip_may_change_beside_the_interface_tests(self):
        clip = (HERE.parent / FIXTURE_PAIR[0]).read_bytes()
        for name in FIXTURE_PAIR:
            with contextlib.redirect_stdout(io.StringIO()):
                privacy(name, clip)
        self.assertRaises(ValueError, privacy, "PlumeUITests/Other.mp4", clip)
        self.assertRaises(ValueError, privacy, "PlumeUITests/Teal.mp4/other.mp4", clip)
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp)

            def attempt(paths, *copies):
                for name, data in zip(FIXTURE_PAIR, copies):
                    (src / name).parent.mkdir(parents=True, exist_ok=True)
                    (src / name).write_bytes(data)
                check_pair(src, paths)

            check_pair(src, ["README.md"])
            attempt(FIXTURE_PAIR, clip, clip)
            for paths, copies in ((FIXTURE_PAIR[:1], (clip, clip)), (FIXTURE_PAIR[1:], (clip, clip)),
                                  (FIXTURE_PAIR, (clip, clip + b"x")), (FIXTURE_PAIR, (b"\0" * 64, b"\0" * 64)),
                                  (FIXTURE_PAIR, (clip + b"\xa9xyz+48.1", clip + b"\xa9xyz+48.1"))):
                self.assertRaises(ValueError, attempt, paths, *copies)
            (src / FIXTURE_PAIR[1]).unlink()
            self.assertRaises(ValueError, check_pair, src, FIXTURE_PAIR)

    def test_every_uikit_bridge_says_why(self):
        reason = "// plume-allow: only UIPasteboard copies an address from a menu.\n"
        with contextlib.redirect_stdout(io.StringIO()):
            for text in ("import SwiftUI\n", "import SwiftUI\nlet options = UITestOptions()\n",
                         "import SwiftUI\n/// Not a UIView.\nlet text = \"UIView\"  // UIView\n",
                         reason + "import UIKit\n", reason + "import SwiftUI\nUIPasteboard.general.url = nil\n"):
                check_bridge("Plume/One.swift", text)
        for text in ("import UIKit\n", "import SwiftUI\nstruct Swipe: UIGestureRecognizerRepresentable {}\n",
                     "import WebKit\nlet color: UIColor\n", "// plume-allow: UIView\nimport UIKit\n",
                     "// plume-allow: a repeating animation that ends with the drag.\nimport UIKit\n",
                     "import UIKit\n" + reason):
            with self.subTest(text=text), self.assertRaises(ValueError):
                check_bridge("Plume/One.swift", text)
        # Every bridge of the project has its reason, not only the ones in a change.
        with contextlib.redirect_stdout(io.StringIO()):
            for folder in ("Plume", "PlumeImageHelper"):
                for path in sorted((HERE.parent / folder).rglob("*.swift")):
                    check_bridge(path.relative_to(HERE.parent).as_posix(), path.read_text())

    def test_private_material(self):
        for name in ("Local.xcconfig", "Steps/demo.png", ".codex/settings", ".env", "run.trace/file",
                     "export.p12", "new.key", "private.log", "db.sqlite-wal"):
            self.assertRaises(ValueError, privacy, name, b"")
        for data in ("DEVELOPMENT_TEAM = " + "Z" * 10, "/Users/" + "private/test",
                     "person" + "@mail.invalid", "-----BEGIN " + "PRIVATE KEY-----"):
            self.assertRaises(ValueError, privacy, "hello.md", data.encode())
        privacy("hello.md", b"person@example.org")

    def test_only_app_copyright_is_public(self):
        owner = plain(APP_COPYRIGHT).casefold().split()[3:5]
        field = f'"value" : "{APP_COPYRIGHT}"'.encode()
        catalog = "Plume/Resources/InfoPlist.xcstrings"
        privacy(catalog, field, owner)
        self.assertRaises(ValueError, privacy, "notes.md", field, owner)
        self.assertRaises(ValueError, privacy, catalog, field + b" extra", owner)
        self.assertRaises(ValueError, privacy, catalog, APP_COPYRIGHT.encode(), owner)

    def test_xcode_missing_skipped_or_failed(self):
        summary = dict(result="Passed", passedTests=1, failedTests=0, skippedTests=0)
        case = dict(nodeType="Test Case", nodeIdentifier="Birds/fly()", result="Passed")
        tests = dict(testNodes=[dict(nodeType="Unit test bundle", name="PlumeTests", children=[case])])
        picks = ["PlumeTests/Birds"]
        self.assertEqual(results(summary, tests, picks), 1)
        for override in (dict(passedTests=0), dict(skippedTests=1), dict(result="Failed")):
            self.assertRaises(ValueError, results, {**summary, **override}, tests, picks)
        self.assertRaises(ValueError, results, summary, tests, ["PlumeUITests/Birds"])
        self.assertRaises(ValueError, results, summary, tests, ["PlumeTests/Birds/other()"])

    def test_release_requires_local_session_and_filter_results(self):
        check = runpy.run_path(str(HERE / "browser-check"))
        self.assertIn("LinkPrivacyTests", check["SUITES"])
        required = check["REQUIRED"]
        self.assertIn("PlumeTests/ChromiumTests/embeddedChromiumRendersPages()", required)
        cases = [dict(nodeType="Test Case", nodeIdentifier=item.split("/", 1)[1], result="Passed")
                 for item in required]
        for name in ("LinkPrivacyTests/temporarySessionRequiresTheSameLiveSpace",
                     "LinkPrivacyTests/confirmedLocalSessionSurvivesPortChange",
                     "LinkPrivacyTests/localResourceRulesMatchOnlyTheApprovedEndpoint",
                     "ChromiumTests/cookiesSurviveRestart", "ChromiumTests/addedExtensionWorks",
                     "ChromiumTests/quitWaitsForEngineExit", "ChromiumTests/siteCookies"):
            missing = name + "()"
            subset = [case for case in cases if case["nodeIdentifier"] != missing]
            summary = dict(result="Passed", passedTests=len(subset), failedTests=0, skippedTests=0)
            tests = dict(testNodes=[dict(nodeType="Unit test bundle", name="PlumeTests", children=subset)])
            self.assertRaises(ValueError, results, summary, tests, required)

    def test_release_diagnostics_never_print_fixture_or_runner_data(self):
        failures = runpy.run_path(str(HERE / "browser-check"))["failed_tests"]
        suite = "BrowserAssistantTests"
        name = suite + "/siteGrantAndZoom"
        path = "PlumeTests/Browser/BrowserAssistantTests.swift"

        def report(identifier=name + "(grant:)", line=42, file=path, state="Failed"):
            issue = {"nodeType": "Failure Message", "name": "private failure text",
                     "sourceLocation": {"filePath": "/private/runner/" + file, "lineNumber": line}}
            arguments = {"nodeType": "Arguments", "name": "secret", "children": [issue, issue]}
            case = {"nodeType": "Test Case", "nodeIdentifier": identifier, "result": state,
                    "name": "untrusted", "children": [arguments]}
            return failures({"testNodes": [{"children": [case]}]}, HERE.parent)

        self.assertEqual(report(), [name + ":42"])
        # Most names are sentences. They count only if the checked-in source has exactly the same one.
        spoken = "ProtectionTests/`The system turned on memory protection for the running app`"
        source = "PlumeTests/App/ProtectionTests.swift"
        self.assertEqual(report(identifier=spoken + "()", file=source), [spoken + ":42"])
        for invalid in ("`A private value`()", "`The system turned on memory protection`()", "`a`\n::error::hidden`()"):
            self.assertEqual(report(identifier="ProtectionTests/" + invalid, file=source), ["ProtectionTests"])
        self.assertEqual(report(state="Passed"), [])
        self.assertEqual(report(identifier="OtherTests/hidden()"), [])
        for invalid in ("missing()", "siteGrantAndZoom(secret)", "siteGrantAndZoom()\n::error::hidden"):
            self.assertEqual(report(identifier=suite + "/" + invalid), [suite])
        for invalid in (-1, 0, True, 10**9, "42\nsecret"):
            self.assertEqual(report(line=invalid), [name])
        self.assertEqual(report(file="Private.swift"), [name])
        self.assertEqual(failures(None, HERE.parent), [])
        self.assertEqual(failures({"testNodes": [None, {"children": 1}]}, HERE.parent), [])


    def test_recording_attaches_to_its_own_process(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            seen = root / "seen"

            def fake(name, script):
                tool = root / name
                tool.write_text("#!/bin/sh\n" + script)
                tool.chmod(0o700)

            def attempt():
                record(["/bin/sleep", "60"], "Time Profiler", 3, root / "run.trace", root / "record.log")

            # The last argument is the process number.
            fake("xcrun", f'for pid; do :; done; echo "$@" > "{seen}"; ps -o stat=,command= -p "$pid" >> "{seen}"\n')
            fake("notifyutil", "exit 0\n")
            with mock.patch.dict(os.environ, PATH=f"{root}:{os.environ['PATH']}"), mock.patch("builtins.print"):
                attempt()
                arguments, process = seen.read_text().splitlines()
                self.assertNotIn("--launch", arguments)
                self.assertRegex(arguments, r"--time-limit 3s .*--attach [0-9]+$")
                self.assertIn("/bin/sleep 60", process)
                pid = int(arguments.split()[-1])
                self.assertRaises(ProcessLookupError, os.kill, pid, 0)

                # The process waits for the recorder. One that never starts leaves nothing behind.
                fake("notifyutil", "exec sleep 60\n")
                fake("xcrun", f'for pid; do :; done; echo "$pid" > "{seen}"; ps -o stat= -p "$pid" >> "{seen}"; exit 1\n')
                self.assertRaises(ValueError, attempt)
                pid, state = seen.read_text().split()
                self.assertTrue(state.startswith("T"), state)
                self.assertRaises(ProcessLookupError, os.kill, int(pid), 0)

    def test_profiles_must_match(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            stamp = dict(tree="new", base="base", sdk="test")
            (path / "checks-1/tests.xcresult").mkdir(parents=True)
            bundle, summary = path / "checks-1/tests.xcresult/Info.plist", path / "checks-1/tests.json"
            bundle.write_text("results")
            save(summary, dict(bundle=fingerprint(bundle)))
            save(path / "checks.json", dict(stamp=stamp, impact=scope(["file.swift"]), tests=[], results="checks-1", runs=["tests"]))
            save(path / "review.json", dict.fromkeys(cli["FIELDS"], "Before 42 and after 43 samples"))
            for kind in ("skills", "apple"):
                save(path / (kind + ".json"), dict(tag="current"))
            validate = cli["validate"]
            recipe = ["base", "test", "start", "Time Profiler", 10]
            contents = ("<trace-toc><run><info><target><process name='Plume Debug'/></target><summary><duration>10.1</duration>"
                        "<template-name>Time Profiler</template-name></summary></info><data><table/></data></run></trace-toc>")
            with mock.patch.dict(validate.__globals__, identity=lambda: stamp, source_tag=lambda: "current", changed=lambda: ["file.swift"],
                                 git=lambda *args: "old"):
                self.assertRaises(ValueError, validate, path)
                for side, tree in (("before", "old"), ("after", "new")):
                    (path / side).mkdir()
                    (path / side / "run.trace").mkdir()
                    (path / side / "run.trace/data").touch()
                    (path / side / "toc.xml").write_text(contents)
                    save(path / (side + ".json"), dict(tree=tree, recipe=recipe, trace=side))
                receipt = validate(path)
                self.assertEqual(receipt, validate(path))
                # What was measured and tested has to be there still when somebody relies on it.
                for lost, change in ((path / "after/toc.xml", "<trace-toc>"), (path / "after/toc.xml", ""),
                                     (path / "after/toc.xml", contents.replace("10.1", "2")),
                                     (path / "before/run.trace/data", None), (bundle, "other results"), (bundle, None),
                                     (summary, None)):
                    with self.subTest(lost=lost.name, change=change):
                        kept = lost.read_text()
                        lost.unlink() if change is None else lost.write_text(change)
                        self.assertRaises(ValueError, validate, path)
                        lost.write_text(kept)
                self.assertEqual(receipt, validate(path))
                save(path / "after.json", dict(tree="new", recipe=recipe, trace="after", samples=1))
                self.assertNotEqual(receipt, validate(path))
                save(path / "after.json", dict(tree="other", recipe=recipe, trace="after"))
                self.assertRaises(ValueError, validate, path)

    def test_developer_icon_keeps_the_original_layers(self):
        source = HERE.parent / "Plume/Resources/Plume.icon"
        with tempfile.TemporaryDirectory() as temp:
            target = Path(temp) / "Lab.icon"
            def label(*args):
                return subprocess.run([sys.executable, "-IB", HERE / "label_icon.py", *args], capture_output=True,
                                      env={"TARGET_TEMP_DIR": temp})
            for _ in range(2):  # The second build replaces the first one's icon.
                self.assertEqual(label(source, target, "Lab").returncode, 0)
            before, after = (json.loads((path / "icon.json").read_text()) for path in (source, target))
            self.assertEqual(after["groups"][1:], before["groups"])
            for file in (source / "Assets").iterdir():
                self.assertEqual(file.read_bytes(), (target / "Assets" / file.name).read_bytes())
            for layer in after["groups"][0]["layers"]:
                self.assertEqual(ET.parse(target / "Assets" / layer["image-name"]).getroot().tag,
                                 "{http://www.w3.org/2000/svg}svg")
            self.assertEqual([p.name for p in Path(temp).iterdir()], ["Lab.icon"])
            # The label sits in the bottom right corner, clear of the feather's tip.
            badge = (target / "Assets/label-badge.svg").read_text()
            self.assertGreater(min(float(y) for y in re.findall(r"[M ](\d+)(?=[HZ])", badge)), 512)
            # One icon serves the Mac, iPhone and iPad.
            self.assertEqual(before["supported-platforms"], {"squares": "shared"})
            full = Path(temp) / "Full.icon"
            shutil.copytree(source, full)
            crowded = dict(before, groups=before["groups"] + before["groups"][:1])
            (full / "icon.json").write_text(json.dumps(crowded))
            self.assertNotEqual(label(full, target, "Lab").returncode, 0)
            self.assertNotEqual(label(source, source, "Lab").returncode, 0)
            self.assertNotEqual(label(source, target, "L" * 40).returncode, 0)

    def test_release_signing_is_added_only_for_a_matching_profile(self):
        runtime = runpy.run_path(str(HERE.parent / "PlumeEngine/runtime.py"))
        prepare, shared = runtime["prepare_release"], runtime["prepare_release"].__globals__
        team = "TEAM" + "0" * 6
        original = f"DEVELOPMENT_TEAM = {team}\n"
        with tempfile.TemporaryDirectory() as temp:
            local = Path(temp) / "Local.xcconfig"
            def run(text, profile, **environment):
                local.write_text(text)
                with mock.patch.dict(shared, REPOSITORY=Path(temp), provisioned=lambda *_: profile), \
                        mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "", **environment}), \
                        contextlib.redirect_stdout(io.StringIO()):
                    prepare()
                    once = local.read_text()
                    prepare()
                self.assertEqual(local.read_text(), once)
                return once
            self.assertEqual(run(original, False), original)
            self.assertEqual(run(original, True), original + runtime["RELEASE_SIGNING"])
            self.assertEqual(run(original, True, GITHUB_ACTIONS="true"), original)
            chosen = original + "PLUME_BUNDLE_ID = org.example.browser\n"
            self.assertEqual(run(chosen, True), chosen)

    def test_one_run_at_a_time_uses_an_app_identity(self):
        name = "fixture." + uuid.uuid4().hex
        try:
            with alone(name):
                with alone(name + ".other"):
                    pass
                with self.assertRaisesRegex(ValueError, "Another check or recording"), alone(name):
                    pass
            with alone(name):  # A finished run leaves nothing that blocks the next one.
                pass
        finally:
            for path in Path(tempfile.gettempdir()).glob(f"plume-{name}*.lock"):
                path.unlink()

    def test_cloud_signing_reaches_only_the_direct_mac_app(self):
        shared, store = ((HERE.parent / name).read_text() for name in ("Plume.xcconfig", "PlumeStore.xcconfig"))
        self.assertRegex(shared, r"(?m)^PLUME_DIRECT_CLOUD = NO$")
        self.assertRegex(store, r"(?m)^PLUME_DIRECT_CLOUD = NO$")
        self.assertIn("PLUME_ENTITLEMENTS = Plume/Plume$(PLUME_CLOUD_FILE_$(PLUME_DIRECT_CLOUD)).entitlements", shared)
        for line in shared.splitlines():
            if line.startswith("SWIFT_ACTIVE_COMPILATION_CONDITIONS"):
                self.assertIn("$(PLUME_CLOUD_CONDITION_$(PLUME_DIRECT_CLOUD))", line)
        # The person's own file comes last, so what it says wins.
        self.assertTrue(shared.rstrip().endswith('#include? "Local.xcconfig"'))

    def test_newer_runtime_must_come_from_the_publisher(self):
        runtime = runpy.run_path(str(HERE.parent / "PlumeEngine/runtime.py"))
        def pin(version, /, **changes):
            file = f"cef_binary_{version}_macosarm64_minimal.tar.xz"
            cef = dict(version=version, file=file, url=runtime["PUBLISHER"] + file.replace("+", "%2B"),
                       bytes=1000, sha256="0" * 64)
            return dict(cef_track="sample", cef={**cef, **changes})
        old, new = "150.0.1+g0000000+chromium-150.0.1.1", "150.0.2+g0000000+chromium-150.0.1.2"
        def offered(data):
            reply = subprocess.CompletedProcess([], 0, json.dumps(data).encode())
            with mock.patch.object(runtime["subprocess"], "run", return_value=reply):
                return runtime["reviewed"](pin(old))
        self.assertEqual(offered(pin(new))["cef"]["version"], new)
        self.assertIsNone(offered(pin(old)))
        self.assertIsNone(offered({**pin(new), "cef_track": "other"}))
        for change in (dict(url="https://example.com/cef.tar.xz"), dict(file="other.tar.xz"), dict(bytes=1 << 40),
                       dict(bytes="1"), dict(version="../150")):
            with self.assertRaises(ValueError):
                offered(pin(new, **change))

    def test_commit_gate(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
            env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
            def call(*args, ok=True):
                result = subprocess.run(args, cwd=root, env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)

            call("git", "init", "-q")
            call("git", "config", "user.name", "Fixture")
            call("git", "config", "user.email", "fixture@example.org")
            shutil.copytree(HERE, root / "AgentTools")
            shutil.copyfile(HERE.parent / "Plume.xcconfig", root / "Plume.xcconfig")
            # The suites that read other parts of the project have their own run. This one is about the hooks.
            for suite in (root / "AgentTools").glob("test_*.py"):
                suite.unlink()
            flow = root / "Plume/Documentation.docc/Essentials/FolderStructure.md"
            flow.parent.mkdir(parents=True)
            flow.write_text("### The flows\n")
            call("git", "add", ".")
            call("git", "commit", "-qm", "Fixture")
            tool = "./AgentTools/plume"
            call("git", "config", "core.hooksPath", "custom")
            call(tool, "install", ok=False)
            call("git", "config", "--unset", "core.hooksPath")
            call(tool, "install")
            call(tool, "start", "../outside", ok=False)
            call(tool, "start", "example")
            readme = root / "README.md"
            readme.write_text("One\n")
            call("git", "add", "README.md")
            call("git", "commit", "-qm", "Unverified", ok=False)
            call(tool, "check")
            call(tool, "finish", ok=False)
            save(root / ".git/plume-maintenance/example/review.json",
                 dict.fromkeys(cli["FIELDS"], "Offline fixture for a documentation change"))
            call(tool, "finish")
            call(tool, "verify")
            readme.write_text("Two\n")
            call("git", "add", "README.md")
            call("git", "commit", "-qm", "Stale", ok=False)
            call(tool, "check")
            call(tool, "finish")
            # Rules that aren't staged can't approve what is. Edits elsewhere stay out of the way.
            rules = root / "AgentTools/policy.py"
            reviewed = rules.read_text()
            rules.write_text(reviewed + "\n# Partial edit\n")
            for step in ("verify", "check", "finish"):
                call(tool, step, ok=False)
            call("git", "commit", "-qm", "Another runner", ok=False)
            rules.write_text(reviewed)
            # The refused check threw the earlier evidence away, so it has to be made again.
            call(tool, "verify", ok=False)
            call(tool, "check")
            call(tool, "finish")
            (root / "AgentTools/json.py").write_text("")
            call(tool, "verify", ok=False)
            (root / "AgentTools/json.py").unlink()
            (root / "AgentTools/Releases.md").write_text("Unrelated edit\n")
            call(tool, "verify")
            call("git", "commit", "-qm", "Update the readme")
            call(tool, "verify", ok=False)


if __name__ == "__main__":
    unittest.main()
