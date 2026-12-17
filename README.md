# AutoStep for iOS

SwiftUI workshop recorder for iPhone with photo capture, dictation, timers, local drafts and upload recovery.

Open [AutoStep.xcodeproj](AutoStep.xcodeproj) in Xcode 16 or newer. Select the AutoStep scheme and an iOS 17+ simulator. Configure your own signing team and bundle identifier for a physical device. Use Product → Test for [the test target](AutoStepTests).

## Code map

- [Editor](AutoStep/Editor.swift) and [controls](AutoStep/Controls.swift) handle the step workflow.
- [Models](AutoStep/Models.swift) handle validation, timing and record state.
- [Library](AutoStep/Library.swift) handles local records.
- [API](AutoStep/API.swift) and [dictation](AutoStep/Dictation.swift) contain the service integrations.

The API base is `https://api.example.invalid`. Use your own compatible test service for login and submission. [Local.xcconfig.example](Local.xcconfig.example) documents optional settings. Copy it to Local.xcconfig locally if needed. Never commit credentials. Production signing and service configuration are excluded. The app icon is a generic replacement.

The project structure and property list were checked on Windows. Xcode compilation, tests and device behavior are unverified.

## 日本語

整備手順を記録する SwiftUI アプリです。写真、作業時間、下書き保存、送信の流れを確認できます。ログインには別途テスト用サーバーが必要です。
