import Foundation
import TeleprompterCore

/// The language of the app's own text. It follows the speech language:
/// 廣東話 and 普通話（繁體） share standard written Chinese in Traditional characters.
enum UILanguage: Equatable, Sendable {
    case english
    case traditional
    case simplified
}

/// Every piece of text the app shows, in English, Traditional and Simplified Chinese.
///
/// Each string keeps its three versions side by side, so a missing translation does not compile.
/// Names of iOS menus (Settings, Files) follow the iPhone's own language instead, because that
/// is what those apps show; see `SystemNames`.
struct UIText {
    let lang: UILanguage

    init(_ lang: UILanguage) {
        self.lang = lang
    }

    private func pick(_ en: String, _ hant: String, _ hans: String) -> String {
        switch lang {
        case .english:
            en
        case .traditional:
            hant
        case .simplified:
            hans
        }
    }

    private var system: SystemNames { .current }

    // MARK: - Starter script

    /// The script shown until you write your own. Never saved, so it follows the language.
    /// Cantonese gets a spoken (口語) version with English where people say it in English,
    /// because that is what the zh-HK recognizer writes down.
    static func starterScript(_ language: SpeechLanguage) -> String {
        switch language {
        case .cantonese:
            """
            歡迎使用 Smart Teleprompter。呢一行字就喺 camera 下面，你望住佢讀，眼神就會貼住個鏡頭。

            撳 record 掣開始。撳暫停，提詞同段片會一齊停低。撳繼續，兩樣就會一齊再行。

            撳停止就會 save 低呢個 take。撳「講稿」就可以寫你自己想講嘅嘢。

            你讀嘅時候，提詞會跟住你把聲行。如果你跳咗一行，或者停低諗嘢，佢會等你，唔會自己衝前。你再開口，佢就會搵返你讀到邊度，然後繼續。

            試下用平時講嘢嘅速度大聲讀出嚟。咬字清楚啲，望住個鏡頭，等啲字跟住你行。如果讀錯咗，再讀一次就得，提詞會追返上嚟。

            好嘅 take 唔一定要完美，最緊要係聽落似你自己。放鬆膊頭，深呼吸，慢慢嚟。準備好就撳停止，睇返你剛才錄低嘅嘢。
            """
        case .english, .mandarinTraditional, .mandarinSimplified:
            UIText(language.ui).writtenStarterScript
        }
    }

    /// The starter script in standard written text, for every language but Cantonese.
    private var writtenStarterScript: String {
        pick(
            Script.placeholder,
            """
            歡迎使用 Smart Teleprompter。這一行就在鏡頭下方，讓你的視線貼近鏡頭。

            按錄影鍵開始。按暫停，提詞和影片會一起停下。按繼續，兩者一起恢復。

            按停止儲存這一段。按「講稿」寫下你自己的內容。

            朗讀時，提詞會跟著你的聲音前進。如果你跳過一行，或停下來思考，它會等你，不會自己跑在前面。當你重新開口，它會找到你讀到的位置，然後繼續。

            試著用平常說話的速度大聲朗讀。咬字清楚，視線看向鏡頭，讓文字跟著你移動。如果讀錯了，再說一次就好，提詞會跟上來。

            好的一段不必完美，只要聽起來像你自己。放鬆肩膀，深呼吸，慢慢來。準備好了就按停止，回顧剛才錄下的內容。
            """,
            """
            欢迎使用 Smart Teleprompter。这一行就在镜头下方，让你的视线贴近镜头。

            按录制键开始。按暂停，提词和视频会一起停下。按继续，两者一起恢复。

            按停止保存这一段。点“讲稿”写下你自己的内容。

            朗读时，提词会跟着你的声音前进。如果你跳过一行，或停下来思考，它会等你，不会自己跑在前面。当你重新开口，它会找到你读到的位置，然后继续。

            试着用平常说话的速度大声朗读。咬字清楚，视线看向镜头，让文字跟着你移动。如果读错了，再说一次就好，提词会跟上来。

            好的一段不必完美，只要听起来像你自己。放松肩膀，深呼吸，慢慢来。准备好了就按停止，回顾刚才录下的内容。
            """
        )
    }

    /// True for any language's starter script, so a language change can swap it.
    static func isStarterScript(_ text: String) -> Bool {
        starterScripts.contains(text)
    }

    private static let starterScripts = Set(SpeechLanguage.allCases.map(starterScript))

    // MARK: - Phases and controls

    func phase(_ phase: SessionPhase) -> String {
        switch phase {
        case .idle:
            pick("Ready", "待機", "待机")
        case .recording:
            pick("Recording", "錄影中", "录制中")
        case .paused:
            pick("Paused", "已暫停", "已暂停")
        }
    }

    var pausedBadge: String { pick("PAUSED", "已暫停", "已暂停") }
    var startRecording: String { pick("Start recording", "開始錄影", "开始录制") }
    var stop: String { pick("Stop", "停止", "停止") }
    var pause: String { pick("Pause", "暫停", "暂停") }
    var resume: String { pick("Resume", "繼續", "继续") }
    var deleteThisTake: String { pick("Delete this take", "刪除這段錄影", "删除这段录像") }
    var deleteQuestion: String { pick("Delete this take?", "要刪除這段錄影嗎？", "要删除这段录像吗？") }
    var deleteTake: String { pick("Delete Take", "刪除錄影", "删除录像") }
    var keepRecording: String { pick("Keep Recording", "繼續錄影", "继续录制") }
    var deleteWarning: String {
        pick(
            "The video and its JSON are deleted. This cannot be undone.",
            "影片和 JSON 會被刪除，無法復原。",
            "视频和 JSON 会被删除，无法恢复。"
        )
    }

    func pausedAt(_ seconds: Int) -> String {
        pick("Paused at \(seconds) seconds", "已暫停，\(seconds) 秒", "已暂停，\(seconds) 秒")
    }

    func recorded(_ seconds: Int) -> String {
        pick("Recorded \(seconds) seconds", "已錄影 \(seconds) 秒", "已录制 \(seconds) 秒")
    }

    // MARK: - Panels

    var script: String { pick("Script", "講稿", "讲稿") }
    var status: String { pick("Status", "狀態", "状态") }
    var collapseScript: String { pick("Collapse script", "收起講稿", "收起讲稿") }
    var collapseStatus: String { pick("Collapse status", "收起狀態", "收起状态") }
    var showScript: String { pick("Show script", "顯示講稿", "显示讲稿") }
    var showStatus: String { pick("Show status", "顯示狀態", "显示状态") }
    var emptyScriptHint: String {
        pick("Tap Script to write what you will say.", "按「講稿」寫下你要說的內容。", "点“讲稿”写下你要说的内容。")
    }
    var holding: String { pick("Holding until you speak", "等你開口說話", "等你开口说话") }
    var language: String { pick("Language", "語言", "语言") }
    func speechLanguage(_ title: String) -> String {
        pick("Speech language: \(title)", "語音語言：\(title)", "语音语言：\(title)")
    }
    var smallerText: String { pick("Smaller text", "縮小文字", "缩小文字") }
    var largerText: String { pick("Larger text", "放大文字", "放大文字") }
    var openTodayFolder: String { pick("Open today's takes in Files", "打開今天的錄影資料夾", "打开今天的录像文件夹") }
    var cancel: String { pick("Cancel", "取消", "取消") }
    var done: String { pick("Done", "完成", "完成") }

    // MARK: - Microphone

    func mic(_ label: String?) -> String {
        guard let label else {
            return pick("Mic: none", "麥克風：無", "麦克风：无")
        }
        return pick("Mic: \(label)", "麥克風：\(label)", "麦克风：\(label)")
    }

    func micAccessibility(_ name: String?) -> String {
        guard let name else {
            return pick("No microphone", "沒有麥克風", "没有麦克风")
        }
        return pick("Recording from \(name)", "正在使用 \(name) 錄音", "正在使用 \(name) 录音")
    }

    // MARK: - Saving

    func busy(_ busy: Busy) -> String {
        switch busy {
        case .saving:
            pick("Saving take…", "正在儲存…", "正在保存…")
        case .deleting:
            pick("Deleting take…", "正在刪除…", "正在删除…")
        }
    }

    func savedAs(_ saved: SavedTake) -> String {
        pick(
            "Saved as \(saved.take) in \(saved.folderName)",
            "已儲存為 \(saved.take)，位於 \(saved.folderName)",
            "已保存为 \(saved.take)，位于 \(saved.folderName)"
        )
    }

    var takeDeleted: String { pick("Take deleted", "已刪除錄影", "已删除录像") }
    var tapToOpenFolder: String { pick("Tap to open the folder", "按一下打開資料夾", "点按打开文件夹") }
    var logNotWritten: String { pick("The take log could not be written", "無法寫入記錄檔", "无法写入记录文件") }
    var openFolder: String { pick("Open the folder.", "打開資料夾。", "打开文件夹。") }

    // MARK: - Status line

    func status(_ status: Status) -> String {
        switch status {
        case .startingCamera:
            pick("Starting the camera.", "正在啟動相機。", "正在启动相机。")
        case .ready:
            pick("Camera ready.", "準備就緒", "准备就绪")
        case let .listening(language):
            pick("Listening for \(language.title).", "正在聆聽\(language.title)。", "正在聆听\(language.title)。")
        case let .phase(phase):
            self.phase(phase)
        case .deletingTake:
            pick("Deleting the take.", "正在刪除這段錄影。", "正在删除这段录像。")
        case .writeScriptFirst:
            pick("Write a script first. Tap Script.", "請先寫講稿，按「講稿」。", "请先写讲稿，点“讲稿”。")
        case .openFilesManually:
            pick(
                "Open the \(system.files) app: \(system.onMyPhone) > Smart Teleprompter.",
                "請打開「\(system.files)」App：\(system.onMyPhone) > Smart Teleprompter。",
                "请打开“\(system.files)”App：\(system.onMyPhone) > Smart Teleprompter。"
            )
        case let .capture(notice):
            capture(notice)
        }
    }

    private func capture(_ notice: CaptureNotice) -> String {
        switch notice {
        case .cameraAccessOff:
            pick(
                "Camera and microphone access is off. Turn both on in \(system.settings).",
                "相機和麥克風權限已關閉，請在「\(system.settings)」中開啟。",
                "相机和麦克风权限已关闭，请在“\(system.settings)”中开启。"
            )
        case .noFrontCamera:
            pick(
                "This device has no front camera. The simulator often has none.",
                "此裝置沒有前置鏡頭，模擬器通常沒有。",
                "此设备没有前置摄像头，模拟器通常没有。"
            )
        case .noMicrophone:
            pick("This device has no microphone.", "此裝置沒有麥克風。", "此设备没有麦克风。")
        case .cameraNotAdded:
            pick("The camera could not be added to the session.", "無法啟用相機。", "无法启用相机。")
        case let .system(message):
            message
        case .cameraNotReady:
            pick("The camera is not ready.", "相機尚未準備好。", "相机尚未准备好。")
        case .noDocuments:
            pick("This device could not find its Documents folder.", "找不到 App 的文件資料夾。", "找不到 App 的文档文件夹。")
        case let .folderNotCreated(name):
            pick("This device could not create the \(name) folder.", "無法建立資料夾 \(name)。", "无法创建文件夹 \(name)。")
        case .recordingFailed:
            pick("The recording failed.", "錄影失敗。", "录制失败。")
        case let .saving(take):
            pick("Saving \(take)…", "正在儲存 \(take)…", "正在保存 \(take)…")
        case let .saved(saved, unexpected):
            savedLine(saved, unexpected: unexpected)
        case .deleted:
            pick("Take deleted.", "已刪除這段錄影。", "已删除这段录像。")
        case let .deleteFailed(take):
            pick(
                "\(take) could not be fully deleted. Remove it in \(system.files).",
                "\(take) 未能完全刪除，請在「\(system.files)」App 中移除。",
                "\(take) 未能完全删除，请在“\(system.files)”App 中移除。"
            )
        }
    }

    private func savedLine(_ saved: SavedTake, unexpected: Bool) -> String {
        var parts: [String] = []
        if unexpected {
            parts.append(pick("The recording stopped.", "錄影已中斷。", "录制已中断。"))
        }
        parts.append(pick(
            "Saved \(saved.take) in \(saved.folderName).",
            "已儲存 \(saved.take) 至 \(saved.folderName)。",
            "已保存 \(saved.take) 至 \(saved.folderName)。"
        ))
        if let mic = saved.mic {
            parts.append(pick("Mic: \(mic).", "麥克風：\(mic)。", "麦克风：\(mic)。"))
        }
        if !saved.sidecarSaved {
            parts.append(pick("The take log could not be written.", "無法寫入記錄檔。", "无法写入记录文件。"))
        }
        return parts.joined(separator: lang == .english ? " " : "")
    }

    // MARK: - Fixed pace

    /// The red warning when voice follow is off. `language` is the speech language picked.
    func pace(_ reason: PaceReason, language: SpeechLanguage) -> String {
        pick("Fixed pace. ", "固定速度。", "固定速度。") + paceReason(reason, language: language)
    }

    private func paceReason(_ reason: PaceReason, language: SpeechLanguage) -> String {
        switch reason {
        case .checking:
            pick("Checking speech recognition.", "正在檢查語音辨識。", "正在检查语音识别。")
        case .speechOff:
            pick(
                "Speech recognition is off in \(system.settings).",
                "語音辨識已在「\(system.settings)」中關閉。",
                "语音识别已在“\(system.settings)”中关闭。"
            )
        case .micNotShared:
            pick(
                "The camera session cannot share its microphone with speech recognition.",
                "相機無法與語音辨識共用麥克風。",
                "相机无法与语音识别共用麦克风。"
            )
        case .speech(.unsupported):
            pick("Speech recognition does not support this language.", "語音辨識不支援這個語言。", "语音识别不支持这个语言。")
        case .speech(.notOnDevice):
            pick(
                "On-device speech for \(language.title) is not on this iPhone yet. "
                    + "Add that language in \(system.keyboards), keep \(system.dictation) on, then reopen the app.",
                "這部 iPhone 尚未安裝\(language.title)的離線語音。"
                    + "請到「\(system.keyboards)」加入這個語言，並保持「\(system.dictation)」開啟，然後重新開啟 App。",
                "这部 iPhone 尚未安装\(language.title)的离线语音。"
                    + "请前往“\(system.keyboards)”添加这个语言，并保持“\(system.dictation)”开启，然后重新打开 App。"
            )
        case .speech(.unavailable):
            pick("Speech recognition is not available right now.", "語音辨識暫時無法使用。", "语音识别暂时无法使用。")
        }
    }
}

/// Names of iOS apps and menus as this iPhone shows them, in its own language.
struct SystemNames {
    let settings: String
    let keyboards: String
    let dictation: String
    let files: String
    let onMyPhone: String

    static let current = SystemNames(preferred: Locale.preferredLanguages.first ?? "en")

    init(preferred: String) {
        let id = preferred.lowercased()
        if id.hasPrefix("zh-hant") || id.hasPrefix("zh-hk") || id.hasPrefix("zh-tw") || id.hasPrefix("zh-mo")
            || id.hasPrefix("yue") {
            settings = "設定"
            keyboards = "設定 > 一般 > 鍵盤 > 鍵盤"
            dictation = "啟用聽寫"
            files = "檔案"
            onMyPhone = "我的 iPhone"
        } else if id.hasPrefix("zh") {
            settings = "设置"
            keyboards = "设置 > 通用 > 键盘 > 键盘"
            dictation = "启用听写"
            files = "文件"
            onMyPhone = "我的 iPhone"
        } else {
            settings = "Settings"
            keyboards = "Settings > General > Keyboard > Keyboards"
            dictation = "Enable Dictation"
            files = "Files"
            onMyPhone = "On My iPhone"
        }
    }
}
