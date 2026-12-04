# 指輪マイク受け口アプリ (RingApp)

自作の指輪型マイク（ボタン＋マイク＋BLE）と組で使う個人用 iPhone アプリ。発話を文字起こしして自分の Muse へ送り、返信をジャービス声でイヤホンへ返す。指輪が届くまでは、画面の PTT ボタン＋iPhone マイクが指輪の代役になる。

## 仕組み（v1 骨格）

1. PTT ボタンを長押し → iPhone マイクで録音（16 kHz mono WAV）
2. iOS 標準の音声認識（Speech framework、ja-JP）で文字起こし
3. K70 上のブリッジへ `POST /turn {text}` → `{replyText, audioBase64?}`（ブリッジ未構築のため、失敗時はモック応答で工程を通す）
4. 返信音声（K70 の tts-effect で合成したジャービス声、PCM 24 kHz）があれば AVAudioEngine で再生、無ければ iOS 標準 TTS で読み上げ
5. ターン履歴をアプリ内に保存

将来の BLE 指輪接続に備え、音声入力は `AudioInputSource` プロトコルで抽象化してある（v1 は `MicrophoneInput` のみ）。

## ビルド

- XcodeGen: `project.yml` からプロジェクトを生成
- CI: `.github/workflows/build.yml`（未署名 IPA をビルドして artifact 化）— 単独リポジトリ化したときに有効になる
- インストール: SideStore で未署名 IPA を署名して入れる（他の自作アプリと同じ手順、拡張なし）

## ファイル

- `Sources/RingApp/` — SwiftUI ソース一式
  - `RingApp.swift` — エントリとタブ構成（話す / 履歴 / 設定）
  - `MainView.swift` — PTT ボタンと状態表示
  - `AppState.swift` — 工程のパイプラインと履歴の保持
  - `AudioInput.swift` — 入力ソースの抽象とマイク実装
  - `SpeechTranscriber.swift` — Speech framework での文字起こし
  - `BridgeClient.swift` — ブリッジ通信とモック応答
  - `ReplyPlayer.swift` — ジャービス PCM 再生 / iOS TTS フォールバック
  - `HistoryView.swift` / `SettingsView.swift` — 履歴と設定（ブリッジ URL）
  - `Config.swift` — ブリッジ URL の初期値（プレースホルダ）
- `Tools/render_icon.swift` — CI でアプリアイコンを描画するスクリプト
