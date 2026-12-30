# AutoStep for iOS

[English](#english) · [日本語](#日本語) · [中文说明 · iPhone 维修工序记录](#中文说明)

## English

SwiftUI workshop recorder for iPhone with photo capture, dictation, timers, local drafts and upload recovery.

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

Open [AutoStep.xcodeproj](AutoStep.xcodeproj) in Xcode 16 or newer. Select the AutoStep scheme and an iOS 17+ simulator. Configure your own signing team and bundle identifier for a physical device. Use Product → Test for [the test target](AutoStepTests).

## Code map

- [Editor](AutoStep/Editor.swift) and [controls](AutoStep/Controls.swift) handle the step workflow.
- [Models](AutoStep/Models.swift) handle validation, timing and record state.
- [Library](AutoStep/Library.swift) handles local records.
- [API](AutoStep/API.swift) and [dictation](AutoStep/Dictation.swift) contain the service integrations.

The API base is `https://api.example.invalid`. Use your own compatible test service for login and submission. [Local.xcconfig.example](Local.xcconfig.example) documents optional settings. Copy it to Local.xcconfig locally if needed. Never commit credentials. Production signing and service configuration are excluded. The app icon is a generic replacement.

The project structure and property list were checked on Windows. Xcode compilation, tests and device behavior are unverified.

---

## 日本語

Android 版と同じ整備記録の流れを SwiftUI で実装しています。作業中の下書きと送信中の記録を分け、写真ごとに送信状態を保存します。

### 実装の見どころ

送信中は記録のコピーを使います。写真に送信先の URL があれば再送を省きます。サーバーへの登録後に端末への保存だけが失敗した場合は、重複登録を防ぐために再送しないよう案内します。

### 実行環境

Xcode 16 以上で [AutoStep.xcodeproj](AutoStep.xcodeproj) を開き、AutoStep スキームと iOS 17 以上のシミュレーターを選択します。**Product → Test** で[テスト](AutoStepTests)を実行できます。ログインと送信には対応するテストサーバーが必要です。

[ローカル保存](AutoStep/Library.swift)と[通信処理](AutoStep/API.swift)を見比べると、登録結果と端末の状態を区別する箇所を確認できます。Windows での構成確認のみで、Xcode でのビルドと実機動作は未検証です。

---

## 中文说明

AutoStep 的 iOS 版使用 SwiftUI，把维修过程拆成可拍照、口述和计时的步骤。未完成的工序可以保存到本机，提交时使用记录副本，并逐张保存照片的上传状态。

**如果服务器已登记成功，手机却没能保存结果怎么办？** 应用会提示用户避免重复提交。对于已经拿到远端地址的照片，后续上传可以跳过。可以对照[记录模型](AutoStep/Models.swift)、[本地存储](AutoStep/Library.swift)和[服务接口](AutoStep/API.swift)查看处理流程。

用 Xcode 16 或更新版本打开 [AutoStep.xcodeproj](AutoStep.xcodeproj)，选择 AutoStep 和 iOS 17 及以上模拟器。登录与提交需要自备兼容测试服务，真机运行还需配置签名。可用 **Product → Test** 运行[测试](AutoStepTests)。

原项目仅在 Windows 上检查过工程结构和属性列表，尚未验证 Xcode 编译、测试及真机表现。
