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
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from checks import results, selected
from instruments import record
from layout import misplaced, order_problems
from policy import APP_COPYRIGHT, plain, privacy, scope, static_checks
from project import build, save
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
                     sorted(private)[0], sorted(private)[0] + ":"):
            with self.subTest(word=word):
                self.assertTrue(leftovers(["Plume", word], private))
        self.assertFalse(leftovers(["Plume", "WKWebView", "Your saved proxy rules", "Reload"], private))

    def store_app(self, root, mobile, words="Plume", links="/System/Library/Frameworks/WebKit.framework/WebKit",
                  manifest=True, protects=True, framework=False, version="0.0.1", extra={}, name="Plume Images"):
        app = root / "Plume.app"
        contents = app if mobile else app / "Contents"
        contents.mkdir(parents=True)
        (contents / "Info.plist").write_bytes(plistlib.dumps(
            {"CFBundleExecutable": "Plume", "CFBundleShortVersionString": version, **extra}))
        if manifest:
            (contents / "PrivacyInfo.xcprivacy").touch()
        if framework:
            (contents / "Frameworks/Extra.framework").mkdir(parents=True)
        if mobile:
            (contents / "Extensions").mkdir()
            (contents / "Extensions/Plume.appexpt").write_bytes(
                plistlib.dumps({"pictures": {"EXRequiresEnhancedSecurity": protects}}))
            (contents / "Extensions/Images.appex").mkdir()
            (contents / "Extensions/Images.appex/Info.plist").write_bytes(
                plistlib.dumps({"CFBundleDisplayName": name} if name else {}))
        answers = [words.encode(), links.encode()]
        with mock.patch("store.subprocess.check_output", side_effect=answers):
            inspect(app, {"_private"})

    def test_store_refuses_an_app_with_parts_that_do_not_belong(self):
        for mobile in (False, True):
            broken = [dict(words="_private"), dict(words="Chromium Embedded"), dict(manifest=False),
                      dict(framework=True), dict(version="0.0.1.3"), dict(extra={"PlumeRelease": "0.0.1.3"}),
                      dict(links="/System/Library/PrivateFrameworks/Secret.framework/Secret")]
            for change in ({}, *broken, *([dict(protects=False), dict(name=None)] if mobile else [])):
                with self.subTest(mobile=mobile, change=change), tempfile.TemporaryDirectory() as tmp:
                    if change:
                        self.assertRaises(ValueError, self.store_app, Path(tmp), mobile, **change)
                    else:
                        self.store_app(Path(tmp), mobile)

    def test_store_apps_are_built_for_changes_to_the_app_only(self):
        import checks
        for name, builds in (("Plume/Tabs/Models/TabsModel.swift", True), ("AgentTools/README.md", False)):
            with self.subTest(path=name), tempfile.TemporaryDirectory() as tmp, \
                    mock.patch.multiple(checks, identity=lambda: {"tree": "t"}, changed=lambda: [name],
                                        static_checks=mock.DEFAULT, build=mock.DEFAULT, run=mock.DEFAULT,
                                        output=lambda *_: "{}", results=lambda *_: 1, check_store=mock.DEFAULT,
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
        self.assertIn("PlumeTests/ProtectionTests", selected(["One", "Two"], ["Screen"], impact))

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
            save(path / "checks.json", dict(stamp=stamp, impact=scope(["file.swift"]), tests=[]))
            save(path / "review.json", dict.fromkeys(cli["FIELDS"], "Before 42 and after 43 samples"))
            for kind in ("skills", "apple"):
                save(path / (kind + ".json"), dict(tag="current"))
            validate = cli["validate"]
            with mock.patch.dict(validate.__globals__, identity=lambda: stamp, source_tag=lambda: "current", changed=lambda: ["file.swift"],
                                 git=lambda *args: "old"):
                self.assertRaises(ValueError, validate, path)
                for side, tree in (("before", "old"), ("after", "new")):
                    (path / side).mkdir()
                    (path / side / "run.trace").mkdir()
                    (path / side / "toc.xml").touch()
                    save(path / (side + ".json"), dict(tree=tree, recipe=["base", "test"], trace=side))
                validate(path)
                save(path / "after.json", dict(tree="other", recipe=["base", "test"], trace="after"))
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
            call("git", "commit", "-qm", "Update the readme")
            call(tool, "verify", ok=False)


if __name__ == "__main__":
    unittest.main()
