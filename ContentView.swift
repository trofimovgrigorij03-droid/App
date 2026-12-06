import SwiftUI

struct ContentView: View {
    @EnvironmentObject var ble: BLEManager
    @State private var showCalibration = false

    private var statusColor: Color {
        guard ble.hasResult else { return .gray }
        switch ble.status {
        case .dry: return .green
        case .airDry: return .orange
        case .wet, .shortCircuit: return .red
        default: return .gray
        }
    }

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 8) {
                Circle()
                    .fill(ble.connection == .connected ? .green :
                          (ble.connection == .disconnected ? .gray : .orange))
                    .frame(width: 10, height: 10)
                Text(ble.connection.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if ble.connection == .connected {
                    Button("Отключиться") { ble.disconnect() }
                } else {
                    Button(ble.connection == .disconnected ? "Подключиться" : "Повторить") {
                        ble.startScan()
                    }
                }
            }

            VStack(spacing: 4) {
                Text("ВЛАЖНОСТЬ")
                    .font(.caption)
                    .tracking(2)
                    .foregroundStyle(.secondary)
                Text(ble.hasResult && ble.status != .searching
                     ? String(format: "%.1f", ble.moisture) : "--.-")
                    .font(.system(size: 82, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                Text("%")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                ProgressView(value: min(max((ble.moisture - 7) / 28, 0), 1))
                    .tint(statusColor)
                    .opacity(ble.hasResult ? 1 : 0.2)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))

            Text(ble.hasResult ? ble.status.title : MoistureStatus.idle.title)
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(statusColor.opacity(0.18), in: Capsule())
                .foregroundStyle(statusColor)

            VStack(spacing: 8) {
                Button { ble.startMeasurement() } label: {
                    Label(ble.isMeasuring ? "Идёт замер…" : "Замерить",
                          systemImage: "waveform.path.ecg")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!ble.canMeasure)

                Button { ble.toggleHold() } label: {
                    Label(ble.isHolding ? "Отпустить" : "Авто-зажим",
                          systemImage: ble.isHolding ? "hand.raised.slash.fill" : "hand.tap.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(ble.isHolding ? .red : .accentColor)
                .disabled(!ble.canHold)
            }

            HStack {
                Label("Температура", systemImage: "thermometer.medium")
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ble.temperature < -100 ? "нет датчика" :
                     String(format: "%.1f °C", ble.temperature))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))

            VStack(alignment: .leading, spacing: 8) {
                Text("Порода дерева")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("Порода", selection: Binding(
                    get: { ble.wood },
                    set: { ble.selectWood($0) }
                )) {
                    ForEach(Wood.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(ble.connection != .connected)
            }

            Button { showCalibration = true } label: {
                Label("Калибровка прибора", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .disabled(ble.connection != .connected)

            Spacer(minLength: 0)
        }
        .padding(20)
        .sheet(isPresented: $showCalibration) {
            CalibrationView().environmentObject(ble)
        }
    }
}

private enum SampleStage: Int, CaseIterable, Identifiable {
    case wet = 0
    case normal = 1
    case dry = 2

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .wet: return "Влажное"
        case .normal: return "Нормальное"
        case .dry: return "Сухое"
        }
    }
}

private struct CalibrationPoint: Identifiable {
    let id: Int
    let wood: Wood
    let stage: SampleStage
    var currentMass: Double?
    var resistance: Double?
    var temperature: Double?
}

private struct CalibrationView: View {
    @EnvironmentObject var ble: BLEManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedWood: Wood = .pine
    @State private var selectedStage: SampleStage = .wet
    @State private var currentMassText = ""
    // Одна конечная сухая масса на породу, общая для всех трёх стадий.
    @State private var dryMassTexts: [String] = ["", "", ""]
    @State private var points: [CalibrationPoint] = Wood.allCases.flatMap { wood in
        SampleStage.allCases.map { stage in
            CalibrationPoint(
                id: wood.rawValue * 3 + stage.rawValue,
                wood: wood,
                stage: stage,
                currentMass: nil,
                resistance: nil,
                temperature: nil
            )
        }
    }
    @State private var notice = "Взвесь образец на каждой стадии. После последней стадии укажи одну сухую массу."

    private var pointIndex: Int { selectedWood.rawValue * 3 + selectedStage.rawValue }
    private var dryMassText: String {
        dryMassTexts[selectedWood.rawValue]
    }
    private var dryMass: Double? {
        parseMass(dryMassText)
    }
    private var currentMass: Double? {
        parseMass(currentMassText)
    }
    private var selectedWoodPoints: [CalibrationPoint] {
        points.filter { $0.wood == selectedWood }
    }
    private var completedCount: Int {
        points.filter { point in
            guard let d = parseMass(dryMassTexts[point.wood.rawValue]),
                  let m = point.currentMass else { return false }
            return d > 0 && m >= d && point.resistance != nil && point.temperature != nil
        }.count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Порода и стадия") {
                    Picker("Порода", selection: $selectedWood) {
                        ForEach(Wood.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: selectedWood) { _, value in
                        ble.selectWood(value)
                        loadCurrentMass()
                    }

                    Picker("Состояние образца", selection: $selectedStage) {
                        ForEach(SampleStage.allCases) { Text($0.title).tag($0) }
                    }
                    .onChange(of: selectedStage) { _, _ in loadCurrentMass() }
                }

                Section("Масса образца") {
                    HStack {
                        Text("Масса на этой стадии, г")
                        Spacer()
                        TextField("Например, 125", text: $currentMassText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 120)
                    }

                    HStack {
                        Text("Итоговая сухая масса, г")
                        Spacer()
                        TextField("После полной сушки", text: Binding(
                            get: { dryMassText },
                            set: { dryMassTexts[selectedWood.rawValue] = $0 }
                        ))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 150)
                    }

                    Text("Сухую массу вводи один раз для выбранной породы после полной сушки образца. Она применяется ко всем трём стадиям. Влажность: (масса стадии − сухая масса) / сухая масса × 100%.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let m = currentMass, let d = dryMass, d > 0, m >= d {
                        LabeledContent("Влажность точки", value: String(format: "%.2f%%", (m - d) / d * 100))
                    }
                }

                Section("Сопротивление") {
                    Button {
                        ble.captureCalibrationPoint()
                    } label: {
                        Label("Снять замер сопротивления", systemImage: "scope")
                    }
                    .disabled(ble.connection != .connected)

                    Text(ble.calibrationMessage.isEmpty ? notice : ble.calibrationMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let r = ble.calibrationResistance, r > 0 {
                        LabeledContent("Сопротивление", value: resistanceText(r))
                    }
                    if let t = ble.calibrationTemperature {
                        LabeledContent("Температура", value: String(format: "%.1f °C", t))
                    }

                    Button("Сохранить эту точку") {
                        saveCurrentPoint()
                    }
                    .disabled(!canSaveCurrentPoint)
                }

                Section("Точки выбранной породы") {
                    ForEach(SampleStage.allCases) { stage in
                        let p = points[selectedWood.rawValue * 3 + stage.rawValue]
                        HStack {
                            Text(stage.title)
                            Spacer()
                            if let m = p.currentMass,
                               let d = dryMass, d > 0, m >= d,
                               let r = p.resistance {
                                VStack(alignment: .trailing) {
                                    Text(String(format: "%.2f%%", (m - d) / d * 100))
                                    Text(resistanceText(r))
                                        .foregroundStyle(.secondary)
                                }
                                .font(.caption)
                            } else {
                                Text("нет данных")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Text("Заполнено точек: \(selectedWoodPoints.filter { $0.currentMass != nil && $0.resistance != nil && $0.temperature != nil }.count)/3 · всего \(completedCount)/9")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        fitAndSaveSelectedWood()
                    } label: {
                        Label("Рассчитать и записать для «\(selectedWood.title)»",
                              systemImage: "checkmark.seal")
                    }
                    .disabled(!canFitSelectedWood)

                    Button(role: .destructive) {
                        resetSelectedWood()
                    } label: {
                        Label("Сбросить калибровку «\(selectedWood.title)»",
                              systemImage: "arrow.counterclockwise")
                    }

                    Text("Для квадратичной модели обязательны все три точки. Сброс затрагивает только выбранную породу.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Калибровка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Готово") {
                        ble.endCalibration()
                        dismiss()
                    }
                }
            }
            .onAppear {
                ble.beginCalibration(for: selectedWood)
                loadCurrentMass()
            }
            .onDisappear {
                ble.endCalibration()
            }
        }
    }

    private var canSaveCurrentPoint: Bool {
        guard let mass = currentMass, let dry = dryMass,
              mass >= dry, dry > 0,
              let r = ble.calibrationResistance, r > 0,
              ble.calibrationTemperature != nil else { return false }
        return ble.calibrationWood == selectedWood
    }

    private var canFitSelectedWood: Bool {
        guard dryMass != nil, let d = dryMass, d > 0 else { return false }
        return selectedWoodPoints.allSatisfy { p in
            guard let m = p.currentMass else { return false }
            return m >= d && p.resistance != nil && p.temperature != nil
        }
    }

    private func parseMass(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }

    private func loadCurrentMass() {
        let p = points[pointIndex]
        currentMassText = p.currentMass.map { String($0) } ?? ""
        ble.selectWood(selectedWood)
    }

    private func saveCurrentPoint() {
        guard let mass = currentMass, let dry = dryMass,
              mass >= dry, dry > 0,
              let resistance = ble.calibrationResistance, resistance > 0,
              let temperature = ble.calibrationTemperature,
              ble.calibrationWood == selectedWood else {
            notice = "Проверь массы и повтори замер сопротивления для выбранной породы."
            return
        }

        points[pointIndex].currentMass = mass
        points[pointIndex].resistance = resistance
        points[pointIndex].temperature = temperature
        notice = "Сохранена точка «\(selectedStage.title)» для породы «\(selectedWood.title)»."
    }

    private func resetSelectedWood() {
        for stage in SampleStage.allCases {
            let index = selectedWood.rawValue * 3 + stage.rawValue
            points[index].currentMass = nil
            points[index].resistance = nil
            points[index].temperature = nil
        }
        dryMassTexts[selectedWood.rawValue] = ""
        ble.resetCalibration(wood: selectedWood)
        loadCurrentMass()
        notice = "Данные и коэффициенты «\(selectedWood.title)» сброшены."
    }

    private func fitAndSaveSelectedWood() {
        guard let dry = dryMass, dry > 0 else {
            notice = "Сначала укажи итоговую сухую массу."
            return
        }

        let group = SampleStage.allCases.compactMap { stage -> (Double, Double)? in
            let p = points[selectedWood.rawValue * 3 + stage.rawValue]
            guard let mass = p.currentMass,
                  let resistance = p.resistance,
                  let temperature = p.temperature,
                  mass >= dry, resistance > 0 else { return nil }

            let moisture = (mass - dry) / dry * 100.0
            let x = log10(resistance / 1_000_000.0)
            let y = moisture + 0.1 * (temperature - 20.0)
            guard x.isFinite, y.isFinite else { return nil }
            return (x, y)
        }

        guard group.count == 3 else {
            notice = "Нужны все три точки: влажное, нормальное и сухое."
            return
        }

        let xs = group.map { $0.0 }
        let ys = group.map { $0.1 }
        let d01 = xs[0] - xs[1]
        let d02 = xs[0] - xs[2]
        let d12 = xs[1] - xs[2]

        guard abs(d01) > 0.0001, abs(d02) > 0.0001, abs(d12) > 0.0001 else {
            notice = "Сопротивления точек слишком близки. Повтори измерения."
            return
        }

        let denominators = [
            (xs[0] - xs[1]) * (xs[0] - xs[2]),
            (xs[1] - xs[0]) * (xs[1] - xs[2]),
            (xs[2] - xs[0]) * (xs[2] - xs[1])
        ]

        var a = 0.0
        var slope = 0.0
        var c = 0.0
        for i in 0..<3 {
            let j = (i + 1) % 3
            let k = (i + 2) % 3
            let factor = ys[i] / denominators[i]
            c += factor
            slope -= factor * (xs[j] + xs[k])
            a += factor * xs[j] * xs[k]
        }
        let b = -slope

        let lowerX = xs.min() ?? 0
        let upperX = xs.max() ?? 0
        let derivativeAtLower = -b + 2.0 * c * lowerX
        let derivativeAtUpper = -b + 2.0 * c * upperX

        guard a.isFinite, b.isFinite, c.isFinite,
              abs(a) <= 100, abs(b) <= 50, abs(c) <= 25,
              derivativeAtLower < 0, derivativeAtUpper < 0 else {
            notice = "Получилась нестабильная модель. Проверь массы и повтори замеры."
            return
        }

        ble.saveCalibration(wood: selectedWood, a: a, b: b, c: c)
        notice = String(format: "Коэффициенты отправлены: a=%.3f, b=%.3f, c=%.3f", a, b, c)
    }

    private func resistanceText(_ resistance: Double) -> String {
        resistance >= 1_000_000
            ? String(format: "%.2f МОм", resistance / 1_000_000)
            : String(format: "%.1f кОм", resistance / 1_000)
    }
}

#Preview {
    ContentView().environmentObject(BLEManager())
}
