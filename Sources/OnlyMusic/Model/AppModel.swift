import AppKit
import AudioSplitEngine
import Observation
import ServiceManagement
import SpeakerLogic

/// 把三件事接到一起：系统里发生了什么、该怎么办（`SpeakerPolicy`）、怎么执行（`RouteEngine`）。
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    struct Speaker: Identifiable, Hashable {
        var uid: String
        var name: String
        var isBluetooth: Bool
        var isConnected: Bool
        var id: String { uid }
    }

    // MARK: 给界面看的

    private(set) var isOn = false
    private(set) var status: Status = .off
    private(set) var speakers: [Speaker] = []
    private(set) var speakerUID: String?
    private(set) var speakerName: String?
    private(set) var speakerVolume: Float?
    private(set) var isSpeakerMuted = false
    private(set) var otherOutputName: String?
    private(set) var otherOutputSymbol = "speaker.wave.2.fill"
    private(set) var musicApps: [MusicApp] = []
    /// 正在出声、并且被送到音箱的 App。
    private(set) var playing: Set<String> = []
    /// 可以加进名单的 App，正在出声的排前面。
    private(set) var candidates: [AudibleApp] = []
    /// 该分流但没成功。
    private(set) var routeProblem: String?
    private(set) var launchesAtLogin = false
    private(set) var loginProblem: String?
    private(set) var permission: CapturePermission = .unknown
    /// 这个版本已经成功把音乐送到过音箱。
    private(set) var hasHeardMusic = false

    var isSpeakerConnected: Bool {
        // 还没选时只认蓝牙的，免得把接着的显示器当成音箱。
        speakers.contains { $0.isConnected && (speakerUID == nil ? $0.isBluetooth : $0.uid == speakerUID) }
    }

    #if !APP_STORE
    private(set) var volumeKeysMode = VolumeKeysMode.mac
    /// 已经在接管音量键。
    private(set) var isListeningToKeys = false

    /// 要接管音量键，但系统还没允许。
    var needsAccessibility: Bool { isOn && volumeKeysMode != .mac && !isListeningToKeys }

    /// 现在按音量键，调的是不是音箱。
    var volumeKeysControlSpeaker: Bool {
        isListeningToKeys && speakerVolume != nil && volumeKeysMode.controlsSpeaker(
            isReady: status == .active && routeProblem == nil,
            isPlaying: !playing.isEmpty
        )
    }
    #endif

    /// 有的音箱只能按它自己身上的按钮调音量。
    var isSpeakerVolumeFixed: Bool { status == .active && speakerVolume == nil }

    var guide: GuideProgress {
        GuideProgress(
            isSpeakerConnected: isSpeakerConnected,
            isSpeakerChosen: speakerUID != nil,
            isOn: isOn,
            permission: permission,
            hasHeardMusic: hasHeardMusic
        )
    }

    // MARK: 内部

    @ObservationIgnored private var policy = SpeakerPolicy()
    @ObservationIgnored private var supervisor = Supervisor()
    @ObservationIgnored private var health = CaptureHealth()
    @ObservationIgnored private var volumeBeforeMute: Float?
    #if !APP_STORE
    @ObservationIgnored private var stepper = VolumeStepper()
    @ObservationIgnored private lazy var volumeKeys = VolumeKeys { [weak self] key, isFine in
        self?.adjustSpeaker(key, isFine: isFine)
    }
    #endif
    @ObservationIgnored private let engine = RouteEngine()
    @ObservationIgnored private let deviceStore = DeviceStore()
    @ObservationIgnored private let processController = AudioProcessController()
    @ObservationIgnored private var routeIDs: [String: Route.ID] = [:]
    @ObservationIgnored private var deviceIDs: [String: UInt32] = [:]
    @ObservationIgnored private var speakerDevice: AudioDeviceInfo?
    @ObservationIgnored private var routeFailures = 0
    @ObservationIgnored private var hasGivenUp = false
    @ObservationIgnored private var recheck: Task<Void, Never>?
    @ObservationIgnored private var processChange: Task<Void, Never>?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var hasStarted = false
    /// 主窗口和菜单栏面板有几个开着。
    @ObservationIgnored private var visibleViews = 0
    @ObservationIgnored private var watchPermissionUntil: TimeInterval = 0
    @ObservationIgnored private var lastPermissionRefresh: TimeInterval = 0
    @ObservationIgnored private var isRefreshingPermission = false

    private static let maxRouteFailures = 5

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var goal: Goal { Goal(isOn: isOn, speakerUID: speakerUID) }

    private init() {
        let preferences = Preferences.load()
        isOn = preferences.isOn
        speakerUID = preferences.speakerUID
        speakerName = preferences.speakerName
        musicApps = preferences.musicApps
        #if !APP_STORE
        volumeKeysMode = preferences.volumeKeys
        followVolumeKeysOwner()
        #endif
        hasHeardMusic = Preferences.hasHeardAudio
        health = CaptureHealth(hasHeardAudio: hasHeardMusic)
    }

    // MARK: - 启动和退出

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        Log.write("\(AppInfo.name) \(AppInfo.version) 启动，\(ProcessInfo.processInfo.operatingSystemVersionString)")

        deviceStore.onDevicesChanged = { [weak self] in self?.deviceListChanged() }
        deviceStore.onDefaultOutputChanged = { [weak self] in self?.evaluate() }
        deviceStore.onDefaultInputChanged = { [weak self] in self?.evaluate() }
        processController.onProcessListChanged = { [weak self] in self?.processesChanged() }
        do {
            try deviceStore.startObserving()
            try processController.startObserving()
        } catch {
            Log.write("监听系统声音失败：\(error)")
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                Log.write("从睡眠唤醒")
                self?.devicesSettled()
            }
        }

        permission = CaptureAccess.current()
        Log.write("系统录音权限：\(permission)")
        launchesAtLogin = SMAppService.mainApp.status == .enabled
        deviceIDs = Dictionary(
            SystemAudio.snapshot(permission: permission).devices.map { ($0.uid, $0.objectID) },
            uniquingKeysWith: { first, _ in first }
        )
        policy.userAskedToStart(at: now)
        if isOn { startWorking() }
        evaluate()
        #if APP_STORE
        // 刚才用的是上次记下的结果，马上核实一遍。
        refreshPermission()
        #endif
    }

    /// 退出前把系统设置还原。
    func shutDown() {
        guard hasStarted else { return }
        stopWorking()
        Log.write("退出")
    }

    // MARK: - 用户操作

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        Log.write(on ? "打开开关" : "关闭开关")
        isOn = on
        save()
        if on {
            chooseOnlyBluetoothSpeaker()
            retry()
            startWorking()
        } else {
            stopWorking()
        }
        evaluate()
    }

    func chooseSpeaker(_ uid: String?) {
        guard uid != speakerUID else { return }
        engine.stopAll()
        policy.speakerChanged()
        speakerUID = uid
        speakerName = speakers.first { $0.uid == uid }?.name
        Log.write("音箱选为 \(speakerName ?? "无")")
        save()
        retry()
    }

    /// 还没选音箱、又只连着一台蓝牙音箱时，不用再问。
    private func chooseOnlyBluetoothSpeaker() {
        guard speakerUID == nil else { return }
        let connected = SystemAudio.snapshot(permission: permission).devices
            .filter { $0.canOutput && $0.logicDevice.kind == .bluetooth }
        if connected.count == 1 { chooseSpeaker(connected[0].uid) }
    }

    func setMusicApp(_ bundleID: String, on: Bool) {
        guard let index = musicApps.firstIndex(where: { $0.bundleID == bundleID }) else { return }
        musicApps[index].isOn = on
        save()
        evaluate()
    }

    func addMusicApp(_ app: AudibleApp) {
        addMusicApp(MusicApp(bundleID: app.bundleID, name: app.displayName, isOn: true))
    }

    /// 从“应用程序”文件夹里选的。
    func addMusicApp(at url: URL) {
        guard let bundleID = Bundle(url: url)?.bundleIdentifier, bundleID != AppInfo.bundleID else { return }
        addMusicApp(MusicApp(bundleID: bundleID, name: FileManager.default.displayName(atPath: url.path), isOn: true))
    }

    private func addMusicApp(_ app: MusicApp) {
        if let index = musicApps.firstIndex(where: { $0.bundleID == app.bundleID }) {
            musicApps[index].isOn = true
        } else {
            musicApps.append(app)
        }
        save()
        refreshCandidates()
        evaluate()
    }

    func removeMusicApp(_ bundleID: String) {
        musicApps.removeAll { $0.bundleID == bundleID && !$0.isPreset }
        save()
        refreshCandidates()
        evaluate()
    }

    func setSpeakerVolume(_ volume: Float) {
        guard let speakerDevice else { return }
        if isSpeakerMuted { setSpeakerMuted(false) }
        volumeBeforeMute = nil
        speakerVolume = volume
        try? DeviceStore.setVolume(volume, of: speakerDevice)
    }

    private func setSpeakerMuted(_ isMuted: Bool) {
        guard let speakerDevice, DeviceStore.canMute(of: speakerDevice) else { return }
        isSpeakerMuted = isMuted
        try? DeviceStore.setMuted(isMuted, of: speakerDevice)
    }

    private func toggleSpeakerMute() {
        guard let speakerDevice, let volume = speakerVolume else { return }
        if DeviceStore.canMute(of: speakerDevice) {
            setSpeakerMuted(!isSpeakerMuted)
        } else if volume > 0 {
            // 有的音箱没有静音，就把音量调到 0，再按一下还原。
            setSpeakerVolume(0)
            volumeBeforeMute = volume
        } else if let before = volumeBeforeMute {
            setSpeakerVolume(before)
        }
    }

    // MARK: 键盘音量键

    #if !APP_STORE
    func setVolumeKeysMode(_ mode: VolumeKeysMode) {
        guard mode != volumeKeysMode else { return }
        Log.write("音量键：\(mode.rawValue)")
        volumeKeysMode = mode
        save()
        updateVolumeKeys()
        if needsAccessibility { VolumeKeys.askForPermission() }
    }

    /// 再弹一次系统的申请窗口，它会带用户去系统设置里对应的那一页。
    func grantAccessibility() {
        VolumeKeys.askForPermission()
    }

    /// 该接管就接管，不该就放手。用户在系统设置里开关权限后，也靠它发现。
    private func updateVolumeKeys() {
        let isWanted = isOn && volumeKeysMode != .mac && VolumeKeys.isAllowed
        if !isWanted { volumeKeys.stop() }
        let isListening = isWanted && volumeKeys.start()
        guard isListening != isListeningToKeys else { return }
        isListeningToKeys = isListening
        Log.write(isListening ? "开始接管音量键" : "不再接管音量键")
    }

    /// 音量键该归谁一变，就告诉答复按键的线程。
    private func followVolumeKeysOwner() {
        volumeKeys.takesOver = withObservationTracking { volumeKeysControlSpeaker } onChange: { [weak self] in
            // 这时值还没变，等这一轮忙完再看。
            Task { @MainActor in self?.followVolumeKeysOwner() }
        }
    }

    private func adjustSpeaker(_ key: VolumeKeys.Key, isFine: Bool) {
        guard let current = speakerVolume else { return }
        if key == .mute {
            toggleSpeakerMute()
        } else {
            setSpeakerVolume(stepper.press(up: key == .up, isFine: isFine, current: current, now: now))
        }
        Log.trace("音量键 \(key) → \(speakerVolume ?? 0) 静音=\(isSpeakerMuted)")
        VolumeHUD.shared.show(
            name: speakerName ?? String(localized: "你的音箱"),
            volume: speakerVolume ?? 0,
            isMuted: isSpeakerMuted
        )
    }
    #else
    private func updateVolumeKeys() {}
    #endif

    /// 重新接管：点了“恢复”“再试一次”，或刚打开开关。
    func retry() {
        startOver()
        policy.userAskedToStart(at: now)
        evaluate()
    }

    private func startOver() {
        hasGivenUp = false
        routeFailures = 0
        routeProblem = nil
        supervisor.reset()
    }

    func grantPermission() {
        if permission == .denied {
            SystemSettings.openAudioCapture()
            watchPermission()
        } else {
            requestPermission()
        }
    }

    func setLaunchesAtLogin(_ on: Bool) {
        loginProblem = nil
        if on, AppInfo.isInTemporaryPlace {
            loginProblem = String(localized: "先退出，把“\(AppInfo.name)”拖进“应用程序”，再重新打开它。")
            return
        }
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginProblem = String(localized: "没有设置成功：\(error.localizedDescription)")
            Log.write("开机启动设置失败：\(error)")
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// 主窗口或菜单栏面板打开时，刷新只有界面才需要的内容。
    func viewAppeared() {
        visibleViews += 1
        launchesAtLogin = SMAppService.mainApp.status == .enabled
        refreshCandidates()
        if permission == .denied { watchPermission() }
        evaluate()
    }

    func viewDisappeared() {
        visibleViews = max(0, visibleViews - 1)
    }

    /// 用户切回这个 App，可能刚从系统设置回来。
    func becameActive() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
        if permission == .denied { refreshPermission() }
        updateVolumeKeys()
    }

    // MARK: - 系统事件

    /// 我们自己建通道也会触发系统的“设备列表变了”。只有真设备增减才算数，
    /// 否则会误以为接下来的切换都是系统自动切的，还会没完没了地重试。
    private func deviceListChanged() {
        let latest = SystemAudio.snapshot(permission: permission).devices
        let ids = Dictionary(latest.map { ($0.uid, $0.objectID) }, uniquingKeysWith: { first, _ in first })
        guard ids != deviceIDs else { return }
        let old = deviceIDs
        deviceIDs = ids

        func names(_ uids: Set<String>, in devices: [AudioDeviceInfo]) -> String {
            devices.filter { uids.contains($0.uid) }.map(\.name).joined(separator: "、") // 不翻译
        }
        let added = Set(ids.keys).subtracting(old.keys)
        Log.write(added.isEmpty ? "有设备断开" : "连上设备：\(names(added, in: latest))")

        // 音箱断开又马上连回来时，旧通道连着的是已经失效的设备。
        if let speakerUID, let before = old[speakerUID], before != ids[speakerUID] { engine.stopAll() }
        devicesSettled()
    }

    private func devicesSettled() {
        startOver()
        policy.devicesChanged(at: now)
        evaluate()
    }

    /// 浏览器之类的 App 会频繁增减进程，合并一下再处理。
    private func processesChanged() {
        processChange?.cancel()
        processChange = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self, !Task.isCancelled else { return }
            if visibleViews > 0 { refreshCandidates() }
            evaluate()
        }
    }

    // MARK: - 判断和执行

    private func evaluate() {
        guard hasStarted else { return }
        let snapshot = SystemAudio.snapshot(permission: permission)
        carryOut(policy.evaluate(snapshot.world, goal: goal, now: now), in: snapshot)
        refreshDisplay(snapshot)
    }

    private func carryOut(_ plan: Plan, in snapshot: SystemAudio.Snapshot) {
        if plan.status != status { Log.write("状态：\(status) → \(plan.status)") }
        status = plan.status
        route(to: hasGivenUp ? nil : plan.musicSpeakerUID)
        applySystemSettings(plan, in: snapshot)
        if let delay = plan.recheckAfter { evaluate(after: delay) }
    }

    /// 这里的名称只进记录，不翻译。
    private func applySystemSettings(_ plan: Plan, in snapshot: SystemAudio.Snapshot) {
        func change(_ what: String, to uid: String?, _ apply: (String) throws -> Void) {
            guard let uid else { return }
            let name = snapshot.devices.first { $0.uid == uid }?.name ?? "未知设备"
            do {
                try apply(uid)
                Log.write("\(what)切到 \(name)")
            } catch {
                Log.write("\(what)没能切到 \(name)：\(error)")
            }
        }
        change("系统输出", to: plan.setDefaultOutputUID) { try DeviceStore.setDefaultOutputDevice(uid: $0) }
        change("提示音", to: plan.setAlertOutputUID) { try SystemAudio.setAlertOutput(uid: $0) }
        change("麦克风", to: plan.setDefaultInputUID) { try DeviceStore.setDefaultInputDevice(uid: $0) }
    }

    private func evaluate(after delay: TimeInterval) {
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.evaluate()
        }
    }

    /// 让勾选的音乐 App 从音箱出来；`nil` 表示全部放回系统默认。
    private func route(to speakerUID: String?) {
        let routes = speakerUID.map { uid in
            musicApps.filter(\.isOn).map { app in
                Route(
                    id: routeID(for: app.bundleID),
                    appBundleID: app.bundleID,
                    appDisplayName: app.name,
                    destinationDeviceUID: uid
                )
            }
        } ?? []
        guard !routes.isEmpty || !engine.liveAggregates.isEmpty else {
            if !hasGivenUp { routeProblem = nil }
            return
        }

        do {
            let (result, failures) = try engine.reconcile(routes: routes)
            for action in result.actions {
                Log.write(describe(action))
                switch action {
                case .create, .update: health.connected(now: now)
                case .destroy: break
                }
            }
            if let failure = failures.first {
                routeFailed(failure.message)
            } else {
                routeFailures = 0
                if !hasGivenUp { routeProblem = nil }
            }
        } catch {
            routeFailed(String(describing: error))
        }
    }

    /// 音箱刚连上的一两秒可能还没准备好，多试几次再告诉用户。
    private func routeFailed(_ message: String) {
        routeFailures += 1
        Log.write("分流失败（第 \(routeFailures) 次）：\(message)")
        // 系统音频服务重启后，旧通道已经失效，修不好，只能从头建。
        engine.stopAll()
        if routeFailures < Self.maxRouteFailures {
            evaluate(after: 1)
        } else {
            routeProblem = message
        }
    }

    private func routeID(for bundleID: String) -> Route.ID {
        if let id = routeIDs[bundleID] { return id }
        let id = Route.ID()
        routeIDs[bundleID] = id
        return id
    }

    /// 只进记录，不翻译。
    private func describe(_ action: ReconcileAction) -> String {
        func apps(_ spec: AggregateSpec) -> String {
            spec.taps.map { "\($0.appBundleID)×\($0.processObjectIDs.count)" }.joined(separator: "、")
        }
        return switch action {
        case let .create(spec): "开始分流：\(apps(spec))"
        case let .update(spec): "更新分流：\(apps(spec))"
        case .destroy: "停止分流"
        }
    }

    // MARK: - 每秒看一次

    private func startWorking() {
        if permission == .notAsked { requestPermission() }
        // 不让系统把后台的我们挂起，但不妨碍 Mac 自动睡眠。
        if activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "把音乐送到音箱" // 不翻译
            )
        }
        updateVolumeKeys()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopWorking() {
        timer?.invalidate()
        timer = nil
        recheck?.cancel()
        processChange?.cancel()
        restoreSystemAndStopRouting()
        updateVolumeKeys()
        playing = []
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func restoreSystemAndStopRouting() {
        let snapshot = SystemAudio.snapshot(permission: permission)
        // 先还原系统输出，再停分流，音乐就不会先跳到 Mac 喇叭。
        applySystemSettings(policy.planForStopping(snapshot.world), in: snapshot)
        for problem in engine.stopAll() { Log.write("停止分流时出错：\(problem)") }
        supervisor.reset()
    }

    private func requestPermission() {
        Log.write("申请系统录音权限")
        CaptureAccess.request { [weak self] in self?.checkPermission() }
    }

    private func checkPermission() {
        let latest = CaptureAccess.current()
        guard latest != permission else { return }
        Log.write("系统录音权限：\(permission) → \(latest)")
        permission = latest
        if latest == .denied { watchPermission() }
        startOver()
        policy.userAskedToStart(at: now)
        evaluate()
    }

    /// 没有权限时，用户多半马上会去系统设置里打开，接下来几分钟勤查一点。
    private func watchPermission() {
        watchPermissionUntil = now + 300
    }

    private func refreshPermission() {
        guard !isRefreshingPermission, now - lastPermissionRefresh > 1.5 else { return }
        isRefreshingPermission = true
        lastPermissionRefresh = now
        CaptureAccess.refresh { [weak self] in
            self?.isRefreshingPermission = false
            self?.checkPermission()
        }
    }

    private func tick() {
        checkPermission()
        if permission == .denied, now < watchPermissionUntil { refreshPermission() }
        updateVolumeKeys()
        refreshVolume()

        let nowPlaying = engine.playingAppBundleIDs
        if nowPlaying != playing { playing = nowPlaying }
        let cycles = engine.cycleCount
        let peak = engine.liveAggregates.flatMap { aggregate in
            aggregate.taps.compactMap { aggregate.peak(forRouteID: $0.routeID) }
        }.max() ?? 0
        Log.trace("tick playing=\(nowPlaying.sorted()) cycles=\(cycles) peak=\(peak) status=\(status)")
        guard status == .active, !engine.liveAggregates.isEmpty else { return }

        switch supervisor.tick(isPlaying: !nowPlaying.isEmpty, cycles: cycles, now: now) {
        case .none:
            break
        case .rearm:
            Log.write("音乐停了一会儿，让通道歇着")
            for problem in engine.rearm() { Log.write(problem) }
        case .rebuild:
            Log.write("通道没反应，重建")
            rebuildRoute()
        case .giveUp:
            stopRouting(because: String(localized: "声音通道没有反应"))
        }

        let hadHeard = health.hasHeardAudio
        switch health.tick(isPlaying: !nowPlaying.isEmpty, peak: peak, now: now) {
        case .fine:
            break
        case .rebuild:
            Log.write("接到的一直是静音，重建通道")
            rebuildRoute()
            // 也可能是用户刚在系统设置里收回了权限。
            refreshPermission()
        case .neverHeard:
            stopRouting(because: String(localized: "接到的全是静音。请检查录音权限，或退出后重新打开"))
            refreshPermission()
        }
        if health.hasHeardAudio, !hadHeard {
            Log.write("第一次成功接到声音")
            Preferences.hasHeardAudio = true
            hasHeardMusic = true
        }
    }

    private func rebuildRoute() {
        engine.stopAll()
        evaluate()
    }

    /// 宁可让音乐从 Mac 喇叭出来，也不能哪里都没声音。
    private func stopRouting(because problem: String) {
        Log.write("放弃分流：\(problem)")
        hasGivenUp = true
        engine.stopAll()
        playing = []
        routeProblem = problem
        // 重新计时，用户点“再试一次”后还有机会。
        health = CaptureHealth(hasHeardAudio: health.hasHeardAudio)
    }

    // MARK: - 刷新界面

    private func refreshDisplay(_ snapshot: SystemAudio.Snapshot) {
        var list = snapshot.devices
            .filter { $0.canOutput && [.bluetooth, .other].contains($0.logicDevice.kind) }
            .sorted { a, b in
                let (x, y) = (a.logicDevice.kind == .bluetooth, b.logicDevice.kind == .bluetooth)
                return x != y ? x : a.name.localizedCompare(b.name) == .orderedAscending
            }
            .map { Speaker(uid: $0.uid, name: $0.name, isBluetooth: $0.logicDevice.kind == .bluetooth, isConnected: true) }
        if let speakerUID, !list.contains(where: { $0.uid == speakerUID }) {
            let connected = snapshot.devices.first { $0.uid == speakerUID && $0.canOutput }
            list.append(Speaker(
                uid: speakerUID,
                name: connected?.name ?? speakerName ?? String(localized: "未知音箱"),
                isBluetooth: true,
                isConnected: connected != nil
            ))
        }
        if list != speakers { speakers = list }
        let otherOutput = snapshot.devices.first { $0.uid == snapshot.world.defaultOutputUID }
        otherOutputName = otherOutput?.name
        otherOutputSymbol = otherOutput?.symbol ?? "speaker.wave.2.fill"
        speakerDevice = snapshot.devices.first { $0.uid == speakerUID && $0.canOutput }
        refreshVolume()
    }

    private func refreshVolume() {
        let volume: Float? = if let speakerDevice, DeviceStore.canSetVolume(of: speakerDevice) {
            DeviceStore.volume(of: speakerDevice)
        } else {
            nil
        }
        if volume != speakerVolume { speakerVolume = volume }
        let isMuted = speakerDevice.flatMap { DeviceStore.isMuted(of: $0) } ?? false
        if isMuted != isSpeakerMuted { isSpeakerMuted = isMuted }
    }

    private func refreshCandidates() {
        let known = Set(musicApps.map(\.bundleID)).union([AppInfo.bundleID])
        let apps = (try? AudioProcessController.audibleApps(excludingBundleIDs: known)) ?? []
        // 控制中心之类的系统后台程序也连着音频服务，没在出声就不用列出来。
        candidates = apps.filter { app in
            app.isRoutable && (app.isProducingOutput || NSRunningApplication
                .runningApplications(withBundleIdentifier: app.bundleID)
                .contains { $0.activationPolicy == .regular })
        }
    }

    private func save() {
        var preferences = Preferences(
            isOn: isOn,
            speakerUID: speakerUID,
            speakerName: speakerName,
            musicApps: musicApps
        )
        #if !APP_STORE
        preferences.volumeKeys = volumeKeysMode
        #endif
        preferences.save()
    }

    // MARK: - 诊断信息

    /// 给开发者看的，不翻译。
    func copyDiagnostics() {
        let snapshot = SystemAudio.snapshot(permission: permission)
        let devices = snapshot.devices.filter(\.canOutput).map { device in
            let marks = [
                device.uid == snapshot.world.defaultOutputUID ? "系统输出" : nil,
                device.uid == speakerUID ? "音箱" : nil,
            ].compactMap { $0 }.joined(separator: "、")
            return "- \(device.name)（\(device.transportDescription)，\(Int(device.nominalSampleRate)) Hz，\(maskedUID(device.uid))）\(marks)"
        }
        // 官网的留言框最多 5000 字，还要留地方写遇到了什么，所以只带放得下的最近记录。
        var recent: [String] = []
        var room = 3500
        for line in Log.lines.reversed() {
            room -= line.count + 1
            guard room >= 0 else { break }
            recent.insert(line, at: 0)
        }
        #if APP_STORE
        let keys = "App Store 版，不带"
        #else
        let keys = "\(volumeKeysMode.rawValue)，在接管：\(isListeningToKeys)"
        #endif
        let text = """
        \(AppInfo.name) \(AppInfo.version)
        \(ProcessInfo.processInfo.operatingSystemVersionString)
        状态：\(status)，权限：\(permission)，问题：\(routeProblem ?? "无")
        音量键：\(keys)
        音乐 App：\(musicApps.filter(\.isOn).map(\.bundleID).joined(separator: "、"))
        正在播放：\(playing.sorted().joined(separator: "、"))

        输出设备：
        \(devices.joined(separator: "\n"))

        最近记录：
        \(recent.joined(separator: "\n"))
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
