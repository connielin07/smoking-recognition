import SwiftUI

@main
struct SmokingWatchApp: App {
    @StateObject private var recorder = MotionRecorder()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ScrollView {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path").font(.title3).foregroundStyle(.orange)
                    Text("腕部動作記錄").font(.headline)
                    Text("ACC + GYRO · 20 Hz").font(.caption)
                    Text(recorder.recording ? "記錄中 · \(recorder.count) 筆" : "準備開始").font(.caption)
                    Button(recorder.recording ? "停止並傳送" : "開始記錄") {
                        if recorder.recording { recorder.stop() }
                        else { _ = recorder.start() }
                    }.tint(recorder.recording ? .red : .orange)
                    Text(recorder.status).font(.caption2).multilineTextAlignment(.center)
                    if !recorder.recording {
                        Button("重試傳送") { recorder.transferPending() }.font(.caption)
                    }
                    Text("請保持此畫面開啟；離開畫面會停止並儲存。").font(.caption2)
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { recorder.stop() }
        }
    }
}
