import SwiftUI

/// Settings: bridge endpoint and an explanation of the voice route.
struct SettingsView: View {
    @AppStorage(BridgeClient.urlDefaultsKey)
    private var bridgeURL: String = Config.defaultBridgeURLString

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ブリッジURL", text: $bridgeURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("初期値に戻す") {
                        bridgeURL = Config.defaultBridgeURLString
                    }
                } header: {
                    Text("ブリッジ（K70）")
                } footer: {
                    Text("自宅サーバーK70のブリッジのアドレスです。自宅ではLAN（192.168.11.100）、外出先ではTailscale（100.100.226.11）に書き換えてください。ブリッジはまだ構築中のため、接続できない間はモック応答になります。")
                }

                Section {
                    LabeledContent("優先", value: "ジャービス声（K70経由）")
                    LabeledContent("不通時", value: "iOS標準TTSにフォールバック")
                } header: {
                    Text("返信の声")
                } footer: {
                    Text("ブリッジが返した音声（K70のtts-effectプロキシで合成したジャービス声）を優先して再生します。音声が無い場合は、この端末の標準音声で返信テキストを読み上げます。")
                }

                Section {
                    LabeledContent("文字起こし", value: "iOS標準（Speech・日本語）")
                    LabeledContent("入力", value: "iPhoneマイク（指輪は将来BLEで接続）")
                } header: {
                    Text("このアプリについて")
                }
            }
            .navigationTitle("設定")
        }
    }
}
