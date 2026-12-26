import SwiftUI

struct ContentView: View {
    @StateObject private var cam = CameraController()
    @State private var panel: Panel?
    @State private var showSettings = false

    enum Panel { case exposure, iso, shutter, wb, focus }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(renderer: cam.preview).ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                Spacer()
                if let message = cam.message {
                    Text(message).font(.footnote).padding(8)
                        .background(.black.opacity(0.7), in: Capsule())
                        .onTapGesture { cam.message = nil }
                        .padding(.bottom, 6)
                }
                if let panel { panelView(panel).transition(.move(edge: .bottom)) }
            }
            .padding(.trailing, 90)

            HStack { Spacer(); sideColumn }
        }
        .statusBarHidden()
        .onAppear { cam.start() }
        .sheet(isPresented: $showSettings) { SettingsView(cam: cam) }
        .animation(.easeOut(duration: 0.15), value: panel)
    }

    // MARK: top readout chips — tap one to open its control panel

    private var topBar: some View {
        let r = cam.readout
        return HStack(spacing: 6) {
            chip(cam.manualExposure ? "M" : String(format: "AE %+.1f", cam.effectiveBias), .exposure)
            chip("ISO \(Int(r.iso))", .iso)
            chip("1/\(Int((1 / max(r.shutter, 0.0001)).rounded()))", .shutter)
            chip(cam.wbLocked ? "\(Int(cam.wbKelvin))K 🔒" : "AWB \(Int(r.kelvin))K", .wb)
            chip(cam.manualFocus ? String(format: "MF %.2f", cam.lensPosition) : "AF", .focus)
            Text(String(format: "CLIP %.1f%%", r.clip * 100))
                .font(.caption.monospacedDigit().bold())
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(r.clip > 0.003 ? Color.red : Color.black.opacity(0.55), in: Capsule())
            Spacer()
            if cam.isRecording {
                Text(String(format: "● %02d:%02d", cam.recordSeconds / 60, cam.recordSeconds % 60))
                    .font(.caption.monospacedDigit().bold()).foregroundColor(.red)
                if r.dropped > 0 { Text("\(r.dropped) drop").font(.caption2).foregroundColor(.orange) }
            }
            Text("\(r.format) · \(cam.codec.rawValue) · \(cam.bitrateMbps)M").font(.caption2).foregroundColor(.secondary)
        }
        .padding(.horizontal, 12).padding(.top, 8)
    }

    private func chip(_ text: String, _ p: Panel) -> some View {
        Button { panel = panel == p ? nil : p } label: {
            Text(text).font(.caption.monospacedDigit().bold())
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(panel == p ? Color.yellow.opacity(0.85) : Color.black.opacity(0.55), in: Capsule())
                .foregroundColor(panel == p ? .black : .white)
        }
    }

    // MARK: right-hand column

    private var sideColumn: some View {
        VStack(spacing: 18) {
            Button { showSettings = true } label: { Image(systemName: "gearshape.fill").font(.title3) }
                .disabled(cam.isRecording)
            Button { cam.previewLook = cam.previewLook == .rec709 ? .flat : .rec709 } label: {
                Text(cam.previewLook == .rec709 ? "709" : "FLAT").font(.caption.bold()).frame(width: 44, height: 28)
                    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
            }
            Button { cam.zebras.toggle() } label: {
                Image(systemName: "line.diagonal").font(.title3)
                    .foregroundColor(cam.zebras ? .yellow : .white)
            }
            Spacer()
            Button(action: cam.toggleRecording) {
                ZStack {
                    Circle().stroke(Color.white, lineWidth: 3).frame(width: 64, height: 64)
                    RoundedRectangle(cornerRadius: cam.isRecording ? 6 : 26)
                        .fill(Color.red).frame(width: cam.isRecording ? 26 : 52, height: cam.isRecording ? 26 : 52)
                }
            }
            Spacer()
        }
        .foregroundColor(.white)
        .padding(.vertical, 16).frame(width: 86)
        .background(Color.black.opacity(0.35))
    }

    // MARK: control panels

    @ViewBuilder
    private func panelView(_ p: Panel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch p {
            case .exposure:
                HStack {
                    Toggle("Manual", isOn: $cam.manualExposure).fixedSize()
                    Toggle("Highlight protect", isOn: $cam.highlightProtect).fixedSize().disabled(cam.manualExposure)
                    Button("Lock current") { cam.lockCurrentExposure() }.disabled(cam.manualExposure)
                }
                if !cam.manualExposure {
                    labeledSlider(String(format: "EV bias %+.1f", cam.evBias), value: $cam.evBias, range: -3...1, step: 0.1)
                } else {
                    Text("Manual: set ISO and shutter with their chips.").font(.caption).foregroundColor(.secondary)
                }
            case .iso:
                if !cam.manualExposure { Text("Turns on manual exposure").font(.caption).foregroundColor(.secondary) }
                labeledSlider("ISO \(Int(cam.iso))", value: Binding(get: { cam.iso },
                                                                 set: { cam.manualExposure = true; cam.iso = $0.rounded() }),
                              range: cam.isoRange, step: 1)
            case .shutter:
                let angle180 = Double(cam.fps * 2)
                HStack {
                    ForEach([angle180] + [60, 100, 120, 250, 500, 1000].filter { $0 != angle180 }, id: \.self) { den in
                        Button(den == angle180 ? "1/\(Int(den)) (180°)" : "1/\(Int(den))") {
                            cam.manualExposure = true
                            cam.shutterDenominator = den
                        }
                        .buttonStyle(.bordered)
                        .tint(cam.shutterDenominator == den ? .yellow : .gray)
                    }
                }
            case .wb:
                HStack {
                    Toggle("Lock", isOn: $cam.wbLocked).fixedSize()
                    Button("Lock current") { cam.lockCurrentWhiteBalance() }
                    ForEach([3200, 4300, 5600, 6500], id: \.self) { k in
                        Button("\(k)K") { cam.wbLocked = true; cam.wbKelvin = Float(k) }.buttonStyle(.bordered)
                    }
                }
                labeledSlider("\(Int(cam.wbKelvin))K", value: $cam.wbKelvin, range: 2500...8000, step: 50)
            case .focus:
                Toggle("Manual focus", isOn: $cam.manualFocus).fixedSize()
                labeledSlider(String(format: "Lens %.2f (0 = close, 1 = far)", cam.lensPosition),
                              value: Binding(get: { cam.lensPosition }, set: { cam.manualFocus = true; cam.lensPosition = $0 }),
                              range: 0...1, step: 0.01)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12).padding(.bottom, 10)
    }

    private func labeledSlider(_ label: String, value: Binding<Float>, range: ClosedRange<Float>, step: Float) -> some View {
        HStack {
            Text(label).font(.caption.monospacedDigit()).frame(width: 190, alignment: .leading)
            Slider(value: value, in: range, step: step)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var cam: CameraController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section("Format") {
                    Picker("Resolution", selection: $cam.resolution) {
                        ForEach(Resolution.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Frame rate", selection: $cam.fps) {
                        ForEach([24, 25, 30], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Picker("Codec", selection: $cam.codec) {
                        ForEach(Recorder.Codec.allCases.filter { $0 != .hevc10 || Recorder.supportsHEVC10 }) {
                            Text($0.rawValue).tag($0)
                        }
                    }
                    Stepper("Bitrate \(cam.bitrateMbps) Mbps", value: $cam.bitrateMbps, in: 10...200, step: 10)
                }
                Section {
                    Toggle("Apple video HDR (EDR)", isOn: $cam.videoHDR)
                    Toggle("Stabilisation", isOn: $cam.stabilization)
                } footer: {
                    Text("EDR = Apple's multi-exposure highlight recovery, only up to 30 fps. Leave it on unless you see ghosting.")
                }
                Section("Monitoring") {
                    Picker("Preview", selection: $cam.previewLook) {
                        ForEach(PreviewLook.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Zebras", isOn: $cam.zebras)
                    HStack {
                        Text("Zebra level \(Int(cam.zebraLevel * 100))%")
                        Slider(value: $cam.zebraLevel, in: 0.80...1.0, step: 0.01)
                    }
                }
                Section {
                    Toggle("Also save to Photos", isOn: $cam.saveToPhotos)
                } footer: {
                    Text("Clips are always kept in Files → On My iPhone → Log Dash. Log Dash \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                }
            }
            .navigationTitle("Log Dash")
            .toolbar { Button("Done") { dismiss() } }
        }
        .navigationViewStyle(.stack)
    }
}
