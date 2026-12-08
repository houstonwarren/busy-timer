import SwiftUI

/// The live workout screen, read from the floor while standing: a giant
/// countdown on top, the red clock bar under it, then the dot grid — one dot
/// per rep, blue when done, red for the set the next chime asks for — and a
/// large counter row. Only the dots resize as targets grow. On a wide,
/// roomy screen the countdown grows to fill the left half and the dots
/// take the right.
struct TimerView: View {
    @Environment(WorkoutStore.self) private var workoutStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let plan: WorkoutPlan

    @State private var engine: WorkoutEngine
    @State private var chimePlayer = ChimePlayer()
    @State private var showSummary = false
    /// Set when the user backs out during the lead-in countdown: the engine
    /// still finishes, but there's nothing to record so no summary shows.
    @State private var cancelled = false

    init(plan: WorkoutPlan, engine: WorkoutEngine? = nil) {
        self.plan = plan
        _engine = State(initialValue: engine ?? WorkoutEngine(plan: plan))
    }

    /// Seconds and tenths shown while running, floored so "26.4" reads
    /// literally: 26 whole seconds and 4 tenths left.
    private var wholeSecondsRemaining: Int {
        Int(engine.timeRemaining)
    }

    private var tenthsRemaining: Int {
        Int(engine.timeRemaining * 10) % 10
    }

    private var statusWord: String {
        switch engine.phase {
        case .ready: "ready"
        case .countingDown: "get ready"
        case .running: "working"
        case .paused: "paused"
        case .finished: "done"
        }
    }

    /// What the countdown is counting toward, in the user's terms. Before
    /// the start it spells out the pace the plan implies.
    private var countdownLabel: String {
        if engine.phase == .ready {
            let secs = String(format: "%.1f", plan.secondsPerChime)
            return plan.repsPerChime == 1
                ? "1 rep every \(secs)s"
                : "\(plan.repsPerChime) reps every \(secs)s"
        }
        if engine.isCountingDown { return "starting in" }
        if plan.repsPerChime == 1 { return "current rep" }
        return "current set · \(engine.repsThisChime) reps"
    }

    private var clockFraction: Double {
        engine.phase == .ready ? 1 : engine.intervalFractionRemaining
    }

    /// The same readout appears above progress in the stacked layouts.
    private var readout: some View {
        VStack(alignment: .leading, spacing: 18) {
            statusHeader
            countdownBlock()
        }
    }

    private var repProgress: some View {
        VStack(alignment: .leading, spacing: 16) {
            RepDotGrid(
                total: plan.targetReps,
                done: engine.completedReps,
                currentSet: engine.phase == .finished ? 0 : engine.repsThisChime
            )
            .frame(minHeight: 100, maxHeight: .infinity)
            counterRow
        }
    }

    private var controlBar: some View {
        controls
            .frame(maxWidth: Theme.contentWidth)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .background(Theme.paper)
    }

    /// Keep the closed and flat layout in one column, scrolling only when needed.
    private var standardLayout: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    readout
                    repProgress
                }
                .frame(maxWidth: Theme.contentWidth)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 18)
                .frame(minHeight: geometry.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            controlBar
        }
    }

    /// Split at the system's fold: countdown above, progress and controls below.
    @available(iOS 27.1, *)
    var tabletopLayout: some View {
        ArrangementView {
            ScrollView {
                readout
                    .frame(maxWidth: Theme.contentWidth)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .paperBackground()
        } secondary: {
            GeometryReader { geometry in
                ScrollView {
                    repProgress
                        .frame(maxWidth: Theme.contentWidth)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .frame(minHeight: geometry.size.height)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                controlBar
            }
            .paperBackground()
        }
        .arrangementViewStyle(.split.axes(.vertical))
    }

    /// Side by side on a wide, roomy screen such as the opened Duo in
    /// landscape: a giant countdown and controls left, dots right. The split
    /// lands on the fold when the device is folded like a book.
    @available(iOS 27.1, *)
    var landscapeLayout: some View {
        ArrangementView {
            GeometryReader { geometry in
                VStack(alignment: .leading, spacing: 0) {
                    statusHeader
                    Spacer(minLength: 18)
                    // two digits plus small tenths fill the pane's width; longer intervals shrink to fit
                    countdownBlock(digitSize: min(geometry.size.width / 1.8, geometry.size.height / 2))
                    Spacer(minLength: 18)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                controlBar
            }
            .paperBackground()
        } secondary: {
            repProgress
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .paperBackground()
        }
        .arrangementViewStyle(.split.axes(.horizontal))
    }

    /// Pick the layout from the fold and the window's shape.
    @available(iOS 27.1, *)
    @ViewBuilder
    private func foldAwareLayout(in geometry: GeometryProxy) -> some View {
        if geometry.reservedRegions(kind: .division).contains(where: {
            $0.isActive && $0.frame.width > $0.frame.height
        }) {
            tabletopLayout
        } else if horizontalSizeClass == .regular && geometry.size.width > geometry.size.height {
            landscapeLayout
        } else {
            standardLayout
        }
    }

    var body: some View {
        GeometryReader { geometry in
            if #available(iOS 27.1, *) {
                foldAwareLayout(in: geometry)
            } else {
                standardLayout
            }
        }
        .paperBackground()
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await chimePlayer.prepare()
        }
        .onAppear {
            engine.onChime = { Task { await chimePlayer.play() } }
            // the phone lies on the floor for the whole session — never sleep here
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: engine.phase) { _, newPhase in
            if newPhase == .finished && !cancelled {
                showSummary = true
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            // whatever path led out of this screen, the engine must not
            // keep ticking (and chiming) behind it
            engine.stop()
        }
        .sheet(isPresented: $showSummary) {
            WorkoutSummaryView(plan: plan, promptedReps: engine.completedReps) { completedReps in
                if let completedReps {
                    workoutStore.add(
                        Workout(
                            burpeeType: plan.burpeeType,
                            targetReps: plan.targetReps,
                            completedReps: completedReps,
                            secondsPerRep: plan.secondsPerRep
                        )
                    )
                }
                showSummary = false
                dismiss()
            }
            .interactiveDismissDisabled()
        }
    }

    private var statusHeader: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                StatusWord(word: statusWord)
                Spacer()
                Text("\(plan.targetReps) × \(plan.burpeeType.rawValue) · \(plan.repsPerChime) per set")
                    .font(.system(size: 10, weight: .semibold))
                    .kerning(1.2)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.grey)
            }
            Rule()
        }
    }

    /// Keep the countdown legible; short windows scroll above the pinned controls.
    private func countdownBlock(digitSize: CGFloat = 104) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if engine.phase == .ready {
                Text(Duration.seconds(plan.totalDuration), format: .time(pattern: .minuteSecond))
                    .font(Theme.display(digitSize))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(Theme.ink)
            } else {
                // tenths ride the baseline small and grey: useful, not shouting
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(wholeSecondsRemaining)")
                        .font(Theme.display(digitSize))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.linear(duration: 0.1), value: wholeSecondsRemaining)
                    Text(".\(tenthsRemaining)")
                        .font(Theme.display(digitSize * 40 / 104))
                        .foregroundStyle(Theme.grey)
                }
            }

            Text(countdownLabel)
                .label(color: Theme.grey)
                .padding(.top, 2)

            // red = time: the interval draining toward the next chime
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.track)
                    Rectangle()
                        .fill(Theme.red)
                        .frame(width: geo.size.width * clockFraction)
                        .animation(.linear(duration: 0.05), value: clockFraction)
                }
            }
            .frame(height: 8)
            .opacity(engine.phase == .paused ? 0.4 : 1)
            .padding(.top, 14)
        }
    }

    /// Done and to-go counts, large enough to read from standing height.
    private var counterRow: some View {
        HStack(alignment: .firstTextBaseline) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(engine.completedReps)")
                    .font(Theme.display(76))
                    .foregroundStyle(Theme.blue)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.3), value: engine.completedReps)
                Text("/\(plan.targetReps)")
                    .font(Theme.display(28))
                    .foregroundStyle(Theme.grey)
            }
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(plan.targetReps - engine.completedReps)")
                    .font(Theme.display(32))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.easeOut(duration: 0.3), value: engine.completedReps)
                Text("to go")
                    .label(color: Theme.grey)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            switch engine.phase {
            case .ready:
                Button("cancel") { dismiss() }
                    .buttonStyle(OutlineBarButtonStyle())
                Button("start") { engine.start() }
                    .buttonStyle(InkBarButtonStyle(showDot: true))

            case .countingDown, .running, .paused:
                Button("stop") {
                    if engine.isCountingDown {
                        // Nothing performed yet — halt the engine and leave.
                        cancelled = true
                        engine.stop()
                        dismiss()
                    } else {
                        engine.stop()
                    }
                }
                .buttonStyle(OutlineBarButtonStyle(tint: Theme.red))

                if engine.phase == .paused {
                    Button("resume") { engine.resume() }
                        .buttonStyle(InkBarButtonStyle())
                } else {
                    Button("pause") { engine.pause() }
                        .buttonStyle(InkBarButtonStyle())
                }

            case .finished:
                EmptyView()
            }
        }
    }
}

/// One dot per rep in a fixed box: blue = done, red = the set the next chime
/// asks for, ink outline = remaining. Dot size adapts so any target up to the
/// hundreds fits without overlap — pick the column count giving the largest
/// dot that fits the box both ways.
struct RepDotGrid: View {
    let total: Int
    let done: Int
    let currentSet: Int

    var body: some View {
        Canvas { ctx, size in
            guard total > 0 else { return }

            // find the best-fitting layout
            var best: (cols: Int, dot: CGFloat, gap: CGFloat) = (1, 0, 0)
            for cols in 6...30 {
                let rows = CGFloat((total + cols - 1) / cols)
                let gap = max(4, 24 / sqrt(rows))
                let dot = min(
                    (size.width - gap * CGFloat(cols - 1)) / CGFloat(cols),
                    (size.height - gap * rows + gap) / rows
                )
                if dot > best.dot { best = (cols, dot, gap) }
            }
            guard best.dot >= 3 else { return }

            // columns spread across the full width; rows top-aligned
            let dot = best.dot
            let xStep = best.cols > 1 ? (size.width - dot) / CGFloat(best.cols - 1) : 0
            let stroke = max(1.2, dot / 8)
            for i in 0..<total {
                let col = i % best.cols
                let row = i / best.cols
                let rect = CGRect(
                    x: CGFloat(col) * xStep,
                    y: CGFloat(row) * (dot + best.gap),
                    width: dot, height: dot
                )
                let path = Path(ellipseIn: rect.insetBy(dx: stroke / 2, dy: stroke / 2))
                if i < done {
                    ctx.fill(Path(ellipseIn: rect), with: .color(Theme.blue))
                } else if i < done + currentSet {
                    ctx.fill(Path(ellipseIn: rect), with: .color(Theme.red))
                } else {
                    ctx.stroke(path, with: .color(Theme.ink), lineWidth: stroke)
                }
            }
        }
    }
}

#Preview {
    NavigationStack {
        TimerView(plan: WorkoutPlan(targetReps: 75, burpeeType: .sixCount, repsPerChime: 2, totalDuration: 120))
    }
    .environment(WorkoutStore(fileURL: URL.temporaryDirectory.appending(path: "preview-workouts.json")))
}
