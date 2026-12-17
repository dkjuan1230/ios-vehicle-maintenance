# AutoStep for iOS

SwiftUI workshop recorder for iPhone with photo capture, dictation, timers, local drafts and upload recovery.

Android 版と同じ整備記録の流れを SwiftUI で実装しています。作業中の下書きと送信中の記録を分け、写真ごとに送信状態を保存します。

<img src="docs/screens/editor.jpg" width="34%" alt="iPhone step editor and timer controls"> <img src="docs/screens/menu.jpg" width="34%" alt="iPhone menu for history and settings">

iPhone recording screen · 工程の入力と履歴メニュー。These screenshots show the original workflow. Login requires a compatible backend.

[Compare the Android implementation](https://github.com/dkjuan1230/android-vehicle-maintenance)

## Architecture · 処理の流れ

```mermaid
flowchart TD
  A[SwiftUI Editor] --> B[Record validation]
  B --> C[Submission copy]
  C --> D[Library.store]
  C --> E[API.upload]
  E -->|Save remote URL per photo| D
  E -->|All photos ready| F[API.submit]
  F -->|Acknowledgement| G[Save synced record]
  G --> D
```

### When the server succeeds but the local save fails

[Editor.submit](AutoStep/Editor.swift) skips photos with a remote URL. After each successful upload it saves the updated copy through [Library](AutoStep/Library.swift). If the server acknowledges submission and the local write then fails, the editor warns the user against sending the record again.

### 実装の見どころ

送信中は記録のコピーを使います。写真に送信先の URL があれば再送を省きます。サーバーへの登録後に端末への保存だけが失敗した場合は、重複登録を防ぐために再送しないよう案内します。

Open [AutoStep.xcodeproj](AutoStep.xcodeproj) in Xcode 16 or newer. Select the AutoStep scheme and an iOS 17+ simulator. Configure your own signing team and bundle identifier for a physical device. Use Product → Test for [the test target](AutoStepTests).

## Code map

- [Editor](AutoStep/Editor.swift) and [controls](AutoStep/Controls.swift) handle the step workflow.
- [Models](AutoStep/Models.swift) handle validation, timing and record state.
- [Library](AutoStep/Library.swift) handles local records.
- [API](AutoStep/API.swift) and [dictation](AutoStep/Dictation.swift) contain the service integrations.

The API base is `https://api.example.invalid`. Use your own compatible test service for login and submission. [Local.xcconfig.example](Local.xcconfig.example) documents optional settings. Copy it to Local.xcconfig locally if needed. Never commit credentials. Production signing and service configuration are excluded. The app icon is a generic replacement.

The project structure and property list were checked on Windows. Xcode compilation, tests and device behavior are unverified.
