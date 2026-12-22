import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('iOS release links only the document picker used by Photo Sorter', () {
    final pickerService = File('lib/services/file_pick_service.dart').readAsStringSync();
    expect(pickerService, contains('FilePicker.getDirectoryPath'));
    expect(pickerService, isNot(contains('FilePicker.pickFiles')));

    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('enable-swift-package-manager: false'));

    final podfile = File('ios/Podfile');
    expect(podfile.existsSync(), isTrue);
    if (podfile.existsSync()) {
      final pods = podfile.readAsStringSync();
      expect(pods, contains('Pod::PICKER_MEDIA = false'));
      expect(pods, contains('Pod::PICKER_AUDIO = false'));
    }

    final podLock = File('ios/Podfile.lock');
    expect(podLock.existsSync(), isTrue);
    if (podLock.existsSync()) {
      final resolvedPods = podLock.readAsStringSync();
      expect(resolvedPods, isNot(contains('DKImagePickerController')));
      expect(resolvedPods, isNot(contains('DKCamera')));
    }

    final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(project, isNot(contains('FlutterGeneratedPluginSwiftPackage')));

    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, isNot(contains('NSCameraUsageDescription')));
    expect(plist, isNot(contains('NSPhotoLibraryUsageDescription')));
    expect(plist, isNot(contains('NSLocationWhenInUseUsageDescription')));
  });

  test('iOS release says why it reads the dates and sizes of files', () {
    final manifest = File('ios/Runner/PrivacyInfo.xcprivacy')
        .readAsStringSync()
        .replaceAll(RegExp(r'\s'), '');
    expect(manifest, contains('<key>NSPrivacyTracking</key><false/>'));
    expect(manifest, contains('<key>NSPrivacyTrackingDomains</key><array/>'));
    expect(manifest, contains('<key>NSPrivacyCollectedDataTypes</key><array/>'));
    expect(
      manifest,
      contains(
        '<key>NSPrivacyAccessedAPITypes</key><array><dict>'
        '<key>NSPrivacyAccessedAPIType</key>'
        '<string>NSPrivacyAccessedAPICategoryFileTimestamp</string>'
        '<key>NSPrivacyAccessedAPITypeReasons</key><array>'
        // Files that the person gave access to, and files of the app's own.
        '<string>3B52.1</string><string>C617.1</string>'
        '</array></dict></array>',
      ),
    );

    // Apple looks for it in the app, so the project has to copy it there.
    final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    String part(String pattern) =>
        RegExp(pattern).firstMatch(project)?.group(1) ?? fail('No $pattern');
    final file = part(
        r'(\w+) /\* PrivacyInfo\.xcprivacy \*/ = \{isa = PBXFileReference;');
    final copy =
        part('(\\w+) /\\* [^*]* \\*/ = \\{isa = PBXBuildFile; fileRef = $file ');
    final folder = part(r'97C146F01CF9000F007C117D /\* Runner \*/ = \{([^}]*)\}');
    final resources =
        part(r'97C146EC1CF9000F007C117D /\* Resources \*/ = \{([^}]*)\}');
    expect(folder, contains(file));
    expect(resources, contains(copy));
  });

  test('Folders from earlier runs do not hold up the first screen', () {
    for (final path in const [
      'ios/Runner/AppDelegate.swift',
      'macos/Runner/MainFlutterWindow.swift',
    ]) {
      expect(
        File(path).readAsStringSync(),
        contains('.withoutUI, .withoutMounting]'),
        reason: path,
      );
    }
  });
}
