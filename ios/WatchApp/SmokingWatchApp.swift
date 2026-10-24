import SwiftUI

@main
struct SmokingWatchApp: App {
    @StateObject private var recorder = MotionRecorder()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                ScrollView {
                    VStack(spacing: 12) {
                        Text("腕部動作記錄").font(.headline)
                        #if RESEARCH_DIAGNOSTICS
                        Text("步行背景試驗").font(.caption)
                        #else
                        Text("ACC + GYRO · 目標 \(Int(recorder.requestedHz)) Hz").font(.caption)
                        #endif
                        #if RESEARCH_DIAGNOSTICS
                        WatchSettingRow(title: "研究取樣率", selection: $recorder.requestedHz,
                                        choices: [("20 Hz", 20.0), ("30 Hz", 30.0) , ("50 Hz", 50.0), ("60 Hz", 60.0)], disabled: recorder.busy)
                        WatchSettingRow(title: "試驗條件", selection: $recorder.trialCondition,
                                        choices: [("靜止", "stationary"), ("手腕動作", "wrist_motion"),
                                                  ("就口", "hand_to_mouth"), ("放下手腕", "wrist_lowering"),
                                                  ("線上 chunk", "online_chunks"), ("離線 chunk", "offline_chunks"),
                                                  ("標注流程", "labels"), ("中斷測試", "interruptions")], disabled: recorder.busy)
                        WatchSettingRow(title: "試驗長度", selection: $recorder.trialDuration,
                                        choices: [("60 秒", 60.0), ("65 分鐘", 3900.0)], disabled: recorder.busy)
                        WatchSettingRow(title: "區塊長度", selection: $recorder.chunkDuration,
                                        choices: [("30 分鐘一個檔案", 1800.0), ("60 分鐘一個檔案", 3600.0)], disabled: recorder.busy)
                        Text("區塊長度決定完整檔案傳送間隔；試驗長度決定何時停止。").font(.caption)
                        if !recorder.busy { Button("匯出診斷") { recorder.exportDiagnostics() } }
                        #endif
                        #if RESEARCH_DIAGNOSTICS
                        if !recorder.busy { Button("授權步行試驗") { recorder.authorizeWorkout() } }
                        Text("僅用於真實步行試驗；可能影響活動圓圈。不儲存健康運動紀錄。").font(.caption2)
                        #endif
                        Text(recorder.phase == "failed" ? "錄製失敗" : recorder.phase == "stopping" ? "正在停止" : recorder.preparing ? "準備中" : recorder.recording ? "記錄中 · \(recorder.count) 筆" : "準備開始").font(.caption)
                        Button(recorder.preparing ? "取消啟動" : recorder.recording ? "停止並傳送" : "開始記錄") {
                            if recorder.busy { recorder.stop() }
                            else { recorder.start() }
                        }.frame(maxWidth: .infinity, minHeight: 56)
                         .tint(recorder.recording ? .red : .orange)
                        Text(recorder.status).font(.caption2).multilineTextAlignment(.center)
                        if !recorder.busy {
                            Button("重試傳送") { recorder.transferPending() }.font(.caption)
                        }
                        #if RESEARCH_DIAGNOSTICS
                        Text("步行工作階段維持背景記錄；強制關閉 App 仍可能中斷。").font(.caption2)
                        #else
                        Text("放下手腕不會主動結束；離開 App 會中斷並儲存。").font(.caption2)
                        #endif
                    }.padding(.horizontal, 4)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            recorder.lifecycle(String(describing: phase))
            if phase == .background && !recorder.backgroundRecordingActive && !recorder.preparing { recorder.stop(reason: "scene_background") }
        }
    }
}

#if RESEARCH_DIAGNOSTICS
/// Full-width navigation rows avoid the tiny watchOS inline Picker interaction.
private struct WatchSettingRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let choices: [(String, Value)]
    let disabled: Bool

    var body: some View {
        NavigationLink {
            WatchSelectionList(title: title, selection: $selection, choices: choices, disabled: disabled)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body)
                    Text(choices.first { $0.1 == selection }?.0 ?? "請選擇")
                        .font(.body).foregroundStyle(.orange)
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(title)
        .accessibilityValue(choices.first { $0.1 == selection }?.0 ?? "請選擇")
    }
}

private struct WatchSelectionList<Value: Hashable>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @Binding var selection: Value
    let choices: [(String, Value)]
    let disabled: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
                ForEach(choices.indices, id: \.self) { index in
                    Button {
                        guard !disabled else { return }
                        selection = choices[index].1
                        dismiss()
                    } label: {
                        HStack {
                            Text(choices[index].0).font(.body).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            if selection == choices[index].1 {
                                Image(systemName: "checkmark").foregroundStyle(.orange)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(Color.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(disabled)
                    .accessibilityValue(selection == choices[index].1 ? "已選擇" : "")
                }
            }.padding(.horizontal, 4)
        }
    }
}
#endif
