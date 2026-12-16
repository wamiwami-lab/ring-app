# 指輪マイク受け口アプリ (RingApp)

自作の指輪型マイク（ボタン＋マイク＋BLE）と組で使う個人用 iPhone アプリ。発話を文字起こしして自分の Muse へ送り、返信をジャービス声でイヤホンへ返す。返信音声は端末内合成（Irodori TTS v5）を優先し、失敗時は K70 経由のジャービス声、次に iOS 標準 TTS へフォールバックする。

## 仕組み（v1 骨格）

1. PTT ボタンを長押し → iPhone マイクで録音（16 kHz mono WAV）
2. 文字起こし（自動: iOS標準とKanaria（K70）を並行実行し先に聞き取れた方、どちらも空なら端末内Haas-jaで聞き直すオフライン保険。経路は設定で変更可）
3. K70 上のブリッジへ `POST /turn {text}` → `{replyText, audioBase64?}`（ブリッジ未構築のため、失敗時はモック応答で工程を通す）
4. 返信テキストを端末内 Irodori（参照音声クローン＋コーラス、文分割）で合成して再生。モデル未取得・合成失敗時はブリッジ音声（K70 の tts-effect、PCM 24 kHz）、それも無ければ iOS 標準 TTS で読み上げ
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
  - `HaasTranscriber.swift` — 端末内Haas-ja文字起こし（モデルDL・SHA-256検証・C FFIブリッジ）
  - `BridgeClient.swift` — ブリッジ通信とモック応答
  - `ReplyPlayer.swift` — 端末内合成音声 / ジャービス PCM 再生 / iOS TTS フォールバック
  - `IrodoriVoice.swift` — Irodori TTS v5 のモデルDL・事前ロード・文分割合成
  - `ChorusEffect.swift` / `JarvisReference.swift` — 本番同一コーラス / 同梱参照音声
- `Packages/IrodoriTTS/` — Irodori SDK のローカル取り込み（v0.3.1＋Swift 6.2互換パッチ、LICENSE/NOTICE参照）
- `Rust/` — Haas-ja推論エンジン（haas-coreをHaas-Voice commit da19dd1から無改変で取り込み、Apache-2.0）＋C FFIラッパー（haas-ffi、staticlib）。CIでaarch64-apple-ios向けにビルドしてRust/lib/へ配置してからxcodebuildする（Rust/CI-UPDATE.md参照）
  - `HistoryView.swift` / `SettingsView.swift` — 履歴と設定（ブリッジ URL、モデルDL・削除、声のON/OFF）
  - `Config.swift` — ブリッジ URL の初期値（プレースホルダ）
- `Tools/render_icon.swift` — CI でアプリアイコンを描画するスクリプト
