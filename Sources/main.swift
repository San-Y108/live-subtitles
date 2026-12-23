import AppKit
import AVFoundation
import Speech

struct LanguagePair {
    let label: String
    let speechLocale: String
    let sourceCode: String
    let targetCode: String
    let sourceName: String
    let targetName: String
}

let languagePairs: [LanguagePair] = [
    LanguagePair(label: "英语 → 中文", speechLocale: "en-US", sourceCode: "en", targetCode: "zh-CN", sourceName: "English", targetName: "简体中文"),
    LanguagePair(label: "中文 → 英语", speechLocale: "zh-CN", sourceCode: "zh-CN", targetCode: "en", sourceName: "中文", targetName: "English"),
    LanguagePair(label: "日语 → 中文", speechLocale: "ja-JP", sourceCode: "ja", targetCode: "zh-CN", sourceName: "日本語", targetName: "简体中文"),
    LanguagePair(label: "韩语 → 中文", speechLocale: "ko-KR", sourceCode: "ko", targetCode: "zh-CN", sourceName: "한국어", targetName: "简体中文"),
    LanguagePair(label: "法语 → 中文", speechLocale: "fr-FR", sourceCode: "fr", targetCode: "zh-CN", sourceName: "Français", targetName: "简体中文"),
    LanguagePair(label: "德语 → 中文", speechLocale: "de-DE", sourceCode: "de", targetCode: "zh-CN", sourceName: "Deutsch", targetName: "简体中文"),
]

struct LLMPreset {
    let name: String
    let baseURL: String
    let model: String
    let isGoogleFree: Bool
}

let llmPresets: [LLMPreset] = [
    LLMPreset(name: "Google 免费翻译", baseURL: "", model: "", isGoogleFree: true),
    LLMPreset(name: "DeepSeek", baseURL: "https://api.deepseek.com/v1/chat/completions", model: "deepseek-chat", isGoogleFree: false),
    LLMPreset(name: "OpenAI", baseURL: "https://api.openai.com/v1/chat/completions", model: "gpt-4o-mini", isGoogleFree: false),
    LLMPreset(name: "Gemini", baseURL: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions", model: "gemini-2.5-flash", isGoogleFree: false),
    LLMPreset(name: "通义千问 (DashScope)", baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions", model: "qwen-turbo", isGoogleFree: false),
    LLMPreset(name: "OpenRouter", baseURL: "https://openrouter.ai/api/v1/chat/completions", model: "google/gemini-2.5-flash", isGoogleFree: false),
    LLMPreset(name: "本地 Ollama", baseURL: "http://127.0.0.1:11434/v1/chat/completions", model: "qwen2.5:7b", isGoogleFree: false),
    LLMPreset(name: "自定义 OpenAI 兼容", baseURL: "https://api.openai.com/v1/chat/completions", model: "gpt-4o-mini", isGoogleFree: false),
]

struct LLMConfig {
    var enabled: Bool
    var presetIndex: Int
    var baseURL: String
    var model: String
    var apiKey: String
    var contextHint: String

    static func load() -> LLMConfig {
        let d = UserDefaults.standard
        return LLMConfig(
            enabled: d.bool(forKey: "llm_enabled"),
            presetIndex: d.integer(forKey: "llm_presetIndex"),
            baseURL: d.string(forKey: "llm_baseURL") ?? "https://api.deepseek.com/v1/chat/completions",
            model: d.string(forKey: "llm_model") ?? "deepseek-chat",
            apiKey: d.string(forKey: "llm_apiKey") ?? "",
            contextHint: d.string(forKey: "llm_contextHint") ?? ""
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(enabled, forKey: "llm_enabled")
        d.set(presetIndex, forKey: "llm_presetIndex")
        d.set(baseURL, forKey: "llm_baseURL")
        d.set(model, forKey: "llm_model")
        d.set(apiKey, forKey: "llm_apiKey")
        d.set(contextHint, forKey: "llm_contextHint")
    }

    var isUsable: Bool {
        guard enabled else { return false }
        let trimmedURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, !trimmedModel.isEmpty else { return false }
        // Local endpoints (Ollama/LM Studio) don't require an API key
        if trimmedURL.contains("127.0.0.1") || trimmedURL.contains("localhost") {
            return true
        }
        return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

final class Translator {
    private let session: URLSession
    private var latestRequestId: Int = 0
    private let lock = NSLock()
    var config: LLMConfig = LLMConfig.load()
    private var recentHistory: [(String, String)] = []

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 12
        self.session = URLSession(configuration: cfg)
    }

    func recordHistory(source: String, target: String) {
        lock.lock()
        recentHistory.append((source, target))
        if recentHistory.count > 4 {
            recentHistory.removeFirst(recentHistory.count - 4)
        }
        lock.unlock()
    }

    func clearHistory() {
        lock.lock()
        recentHistory.removeAll()
        lock.unlock()
    }

    func translateLive(text: String, pair: LanguagePair, completion: @escaping (String?) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion("")
            return
        }

        lock.lock()
        latestRequestId += 1
        let reqId = latestRequestId
        let activeConfig = config
        let historySnapshot = recentHistory
        lock.unlock()

        let deliver: (String?) -> Void = { [weak self] result in
            guard let self = self else { return }
            self.lock.lock()
            let isLatest = (reqId == self.latestRequestId)
            self.lock.unlock()
            guard isLatest else { return }
            completion(result)
        }

        if activeConfig.isUsable {
            translateWithLLM(text: trimmed, pair: pair, config: activeConfig, history: historySnapshot) { [weak self] llmResult, _ in
                if let llmResult = llmResult, !llmResult.isEmpty {
                    deliver(llmResult)
                } else {
                    self?.translateWithGoogle(text: trimmed, from: pair.sourceCode, to: pair.targetCode, completion: deliver)
                }
            }
        } else {
            translateWithGoogle(text: trimmed, from: pair.sourceCode, to: pair.targetCode, completion: deliver)
        }
    }

    func translateFinal(text: String, pair: LanguagePair, completion: @escaping (String?) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion("")
            return
        }

        lock.lock()
        let activeConfig = config
        let historySnapshot = recentHistory
        lock.unlock()

        if activeConfig.isUsable {
            translateWithLLM(text: trimmed, pair: pair, config: activeConfig, history: historySnapshot) { [weak self] llmResult, _ in
                if let llmResult = llmResult, !llmResult.isEmpty {
                    completion(llmResult)
                } else {
                    self?.translateWithGoogle(text: trimmed, from: pair.sourceCode, to: pair.targetCode, completion: completion)
                }
            }
        } else {
            translateWithGoogle(text: trimmed, from: pair.sourceCode, to: pair.targetCode, completion: completion)
        }
    }

    func testLLM(config: LLMConfig, completion: @escaping (Bool, String) -> Void) {
        let pair = languagePairs[0]
        let start = CFAbsoluteTimeGetCurrent()
        translateWithLLM(text: "Hello, welcome to today's lecture.", pair: pair, config: config, history: []) { result, errorMsg in
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            if let result = result, !result.isEmpty {
                completion(true, "连接成功（\(ms)ms）：\(result)")
            } else {
                completion(false, errorMsg ?? "请求失败，请检查 Base URL、Model 与 API Key")
            }
        }
    }

    private func normalizedChatEndpoint(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.hasSuffix("/chat/completions") {
            if s.hasSuffix("/v1") || s.hasSuffix("/openai") || s.hasSuffix("/compatible-mode/v1") {
                s += "/chat/completions"
            } else if !s.contains("/chat/completions") {
                s += "/v1/chat/completions"
            }
        }
        return URL(string: s)
    }

    private func translateWithLLM(
        text: String,
        pair: LanguagePair,
        config: LLMConfig,
        history: [(String, String)],
        completion: @escaping (String?, String?) -> Void
    ) {
        guard let url = normalizedChatEndpoint(config.baseURL) else {
            completion(nil, "无效的 Base URL")
            return
        }

        var systemPrompt = """
        You are a real-time lecture subtitle translator. Translate the user's \(pair.sourceName) speech transcript into natural, accurate, concise \(pair.targetName).
        Rules:
        1. Output ONLY the translated \(pair.targetName) text—no explanations, quotes, prefixes, or markdown.
        2. Silently fix obvious speech-recognition typos using context.
        3. Keep it concise and easy to read as live subtitles.
        """
        let hint = config.contextHint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !hint.isEmpty {
            systemPrompt += "\n4. Lecture topic / glossary context: \(hint)"
        }

        var messages: [[String: String]] = [
            ["role": "system", "content": systemPrompt]
        ]

        if !history.isEmpty {
            let ctx = history.suffix(3).map { "\($0.0) => \($0.1)" }.joined(separator: "\n")
            messages.append(["role": "user", "content": "Recent lecture context (for reference only, do not re-translate):\n\(ctx)"])
            messages.append(["role": "assistant", "content": "Understood."])
        }

        messages.append(["role": "user", "content": text])

        var body: [String: Any] = [
            "model": config.model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": messages,
            "temperature": 0.2,
            "max_tokens": 256,
        ]
        // Disable slow reasoning/thinking tokens for models that support it if needed
        if config.model.lowercased().contains("qwen") {
            body["enable_thinking"] = false
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        guard let httpBody = try? JSONSerialization.data(withJSONObject: body) else {
            completion(nil, "请求序列化失败")
            return
        }
        request.httpBody = httpBody

        session.dataTask(with: request) { data, response, error in
            if let error = error {
                completion(nil, "网络错误：\(error.localizedDescription)")
                return
            }
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data = data else {
                completion(nil, "空响应（HTTP \(statusCode)）")
                return
            }

            if statusCode < 200 || statusCode >= 300 {
                let errText = String(data: data, encoding: .utf8)?.prefix(180) ?? ""
                completion(nil, "HTTP \(statusCode)：\(errText)")
                return
            }

            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[String: Any]],
               let first = choices.first,
               let msg = first["message"] as? [String: Any],
               let content = msg["content"] as? String {
                let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
                completion(cleaned.isEmpty ? nil : cleaned, nil)
                return
            }

            completion(nil, "无法解析大模型返回格式")
        }.resume()
    }

    private func translateWithGoogle(text: String, from: String, to: String, completion: @escaping (String?) -> Void) {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: from),
            URLQueryItem(name: "tl", value: to),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text),
        ]

        guard let url = components.url else {
            completion(nil)
            return
        }

        session.dataTask(with: url) { data, _, error in
            guard error == nil, let data = data else {
                completion(nil)
                return
            }
            if let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
               let sentences = json.first as? [Any] {
                var result = ""
                for item in sentences {
                    if let pair = item as? [Any], let translated = pair.first as? String {
                        result += translated
                    }
                }
                completion(result.isEmpty ? nil : result)
                return
            }
            completion(nil)
        }.resume()
    }
}

final class SettingsWindowController: NSWindowController {
    private var presetPopup: NSPopUpButton!
    private var baseURLField: NSTextField!
    private var modelField: NSTextField!
    private var apiKeyField: NSSecureTextField!
    private var contextHintField: NSTextField!
    private var testStatusLabel: NSTextField!
    private var testButton: NSButton!

    private let translator: Translator
    private var onSave: (LLMConfig) -> Void

    init(translator: Translator, onSave: @escaping (LLMConfig) -> Void) {
        self.translator = translator
        self.onSave = onSave

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "大模型翻译设置"
        win.level = .floating
        win.center()
        super.init(window: win)
        setupUI()
        loadFromConfig(translator.config)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        guard let content = window?.contentView else { return }

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -16),
        ])

        presetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for p in llmPresets {
            presetPopup.addItem(withTitle: p.name)
        }
        presetPopup.target = self
        presetPopup.action = #selector(presetChanged)

        baseURLField = NSTextField(string: "")
        baseURLField.placeholderString = "https://api.deepseek.com/v1/chat/completions"

        modelField = NSTextField(string: "")
        modelField.placeholderString = "deepseek-chat / gpt-4o-mini / gemini-2.5-flash"

        apiKeyField = NSSecureTextField(string: "")
        apiKeyField.placeholderString = "粘贴你的 API Key（本地 Ollama 可留空）"

        contextHintField = NSTextField(string: "")
        contextHintField.placeholderString = "可选：讲座主题或专业术语（如：大模型架构、量化金融、分子生物学）"

        stack.addArrangedSubview(makeRow(label: "翻译引擎：", view: presetPopup))
        stack.addArrangedSubview(makeRow(label: "Base URL：", view: baseURLField))
        stack.addArrangedSubview(makeRow(label: "Model：", view: modelField))
        stack.addArrangedSubview(makeRow(label: "API Key：", view: apiKeyField))
        stack.addArrangedSubview(makeRow(label: "讲座术语：", view: contextHintField))

        testStatusLabel = NSTextField(wrappingLabelWithString: "提示：支持所有 OpenAI 兼容接口；请求失败时会自动回退到 Google 翻译。")
        testStatusLabel.font = .systemFont(ofSize: 11)
        testStatusLabel.textColor = .secondaryLabelColor
        testStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(testStatusLabel)
        testStatusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let btnBar = NSStackView()
        btnBar.orientation = .horizontal
        btnBar.spacing = 10
        btnBar.translatesAutoresizingMaskIntoConstraints = false

        testButton = NSButton(title: "测试连接", target: self, action: #selector(testConnection))
        testButton.bezelStyle = .rounded

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(cancelClicked))
        cancelBtn.bezelStyle = .rounded

        let saveBtn = NSButton(title: "保存并启用", target: self, action: #selector(saveClicked))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"

        [testButton, spacer, cancelBtn, saveBtn].forEach { btnBar.addArrangedSubview($0) }
        stack.addArrangedSubview(btnBar)
        btnBar.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func makeRow(label: String, view: NSView) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false

        let lbl = NSTextField(labelWithString: label)
        lbl.alignment = .right
        lbl.font = .systemFont(ofSize: 13)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.widthAnchor.constraint(equalToConstant: 78).isActive = true

        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true

        row.addArrangedSubview(lbl)
        row.addArrangedSubview(view)
        return row
    }

    private func loadFromConfig(_ cfg: LLMConfig) {
        let idx = (cfg.enabled && cfg.presetIndex > 0 && cfg.presetIndex < llmPresets.count) ? cfg.presetIndex : 0
        presetPopup.selectItem(at: idx)
        baseURLField.stringValue = cfg.baseURL
        modelField.stringValue = cfg.model
        apiKeyField.stringValue = cfg.apiKey
        contextHintField.stringValue = cfg.contextHint
        updateFieldStates()
    }

    private func updateFieldStates() {
        let idx = presetPopup.indexOfSelectedItem
        let isGoogle = (idx >= 0 && idx < llmPresets.count) ? llmPresets[idx].isGoogleFree : true
        baseURLField.isEnabled = !isGoogle
        modelField.isEnabled = !isGoogle
        apiKeyField.isEnabled = !isGoogle
        contextHintField.isEnabled = !isGoogle
        testButton.isEnabled = !isGoogle
    }

    private func buildConfig() -> LLMConfig {
        let idx = max(0, presetPopup.indexOfSelectedItem)
        let isGoogle = llmPresets[idx].isGoogleFree
        return LLMConfig(
            enabled: !isGoogle,
            presetIndex: idx,
            baseURL: baseURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            model: modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            contextHint: contextHintField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    @objc private func presetChanged() {
        let idx = presetPopup.indexOfSelectedItem
        guard idx >= 0 && idx < llmPresets.count else { return }
        let preset = llmPresets[idx]
        if !preset.isGoogleFree {
            baseURLField.stringValue = preset.baseURL
            modelField.stringValue = preset.model
        }
        updateFieldStates()
    }

    @objc private func testConnection() {
        let cfg = buildConfig()
        testStatusLabel.textColor = .secondaryLabelColor
        testStatusLabel.stringValue = "正在测试连接..."
        testButton.isEnabled = false

        translator.testLLM(config: cfg) { [weak self] ok, msg in
            DispatchQueue.main.async {
                self?.testButton.isEnabled = true
                self?.testStatusLabel.textColor = ok ? .systemGreen : .systemRed
                self?.testStatusLabel.stringValue = msg
            }
        }
    }

    @objc private func cancelClicked() {
        close()
    }

    @objc private func saveClicked() {
        let cfg = buildConfig()
        cfg.save()
        onSave(cfg)
        close()
    }
}

final class AudioLevelView: NSView {
    var level: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let bgPath = NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3)
        NSColor.white.withAlphaComponent(0.15).setFill()
        bgPath.fill()

        let clamped = max(0, min(1, level))
        if clamped > 0.01 {
            let fillRect = NSRect(x: 0, y: 0, width: bounds.width * clamped, height: bounds.height)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 3, yRadius: 3)
            let color: NSColor = clamped > 0.8 ? .systemYellow : .systemGreen
            color.setFill()
            fillPath.fill()
        }
    }
}

final class SubtitleWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: SubtitleWindow!
    private var settingsController: SettingsWindowController?
    private var statusDot: NSView!
    private var statusLabel: NSTextField!
    private var levelView: AudioLevelView!
    private var langPopup: NSPopUpButton!
    private var llmButton: NSButton!
    private var toggleButton: NSButton!
    private var prevSourceLabel: NSTextField!
    private var prevTargetLabel: NSTextField!
    private var liveSourceLabel: NSTextField!
    private var liveTargetLabel: NSTextField!

    private let audioEngine = AVAudioEngine()
    private var speechRecognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let requestLock = NSLock()

    private let translator = Translator()
    private var selectedPairIndex = 0
    private var isListening = false
    private var fontSize: CGFloat = 20

    private var currentLiveText = ""
    private var lastTranslatedText = ""
    private var translateDebounceTimer: Timer?
    private var silenceCommitTimer: Timer?
    private var sessionRolloverTimer: Timer?
    private var lastLevelUpdate: TimeInterval = 0
    private var generation: Int = 0

    private var transcriptURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupTranscriptFile()
        setupWindow()
        requestPermissionsAndStart()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopListening()
    }

    private func setupTranscriptFile() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
        let dir = docs.appendingPathComponent("LiveSubtitles/transcripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "lecture-\(formatter.string(from: Date())).md"
        let url = dir.appendingPathComponent(filename)
        let header = "# 讲座双语字幕记录 (\(formatter.string(from: Date())))\n\n"
        try? header.write(to: url, atomically: true, encoding: .utf8)
        transcriptURL = url
    }

    private func appendTranscript(source: String, target: String) {
        guard let url = transcriptURL else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let ts = formatter.string(from: Date())
        let entry = "- **[\(ts)]** \(source)\n  > \(target)\n\n"
        if let data = entry.data(using: .utf8),
           let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        }
    }

    private func engineTag() -> String {
        if translator.config.isUsable {
            return "LLM:\(translator.config.model)"
        }
        return "Google"
    }

    private func updateListeningStatus() {
        let pair = languagePairs[selectedPairIndex]
        if isListening {
            setStatus("收音中 · \(pair.label) · \(engineTag())", color: .systemGreen)
        } else {
            setStatus("已暂停 · \(engineTag())", color: .systemGray)
        }
        llmButton.title = translator.config.isUsable ? "大模型 ✓" : "大模型"
    }

    private func setupWindow() {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width: CGFloat = min(960, screenFrame.width - 80)
        let height: CGFloat = 200
        let x = screenFrame.midX - width / 2
        let y = screenFrame.minY + 36

        window = SubtitleWindow(
            contentRect: NSRect(x: x, y: y, width: width, height: height),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 600, height: 150)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedWhite: 0.07, alpha: 0.86).cgColor
        container.layer?.cornerRadius = 16
        container.layer?.borderWidth = 1
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        window.contentView = container

        // Top control bar
        let topBar = NSStackView()
        topBar.orientation = .horizontal
        topBar.alignment = .centerY
        topBar.spacing = 7
        topBar.translatesAutoresizingMaskIntoConstraints = false

        statusDot = NSView()
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 5
        statusDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            statusDot.widthAnchor.constraint(equalToConstant: 10),
            statusDot.heightAnchor.constraint(equalToConstant: 10),
        ])

        statusLabel = NSTextField(labelWithString: "正在请求麦克风与语音权限...")
        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = NSColor.white.withAlphaComponent(0.85)

        levelView = AudioLevelView()
        levelView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            levelView.widthAnchor.constraint(equalToConstant: 56),
            levelView.heightAnchor.constraint(equalToConstant: 6),
        ])

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        langPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        langPopup.controlSize = .small
        langPopup.font = .systemFont(ofSize: 12)
        for pair in languagePairs {
            langPopup.addItem(withTitle: pair.label)
        }
        langPopup.target = self
        langPopup.action = #selector(languageChanged)

        llmButton = makeSmallButton(title: translator.config.isUsable ? "大模型 ✓" : "大模型", action: #selector(openLLMSettings))
        toggleButton = makeSmallButton(title: "暂停", action: #selector(toggleListening))
        let fontDownBtn = makeSmallButton(title: "A-", action: #selector(decreaseFont))
        let fontUpBtn = makeSmallButton(title: "A+", action: #selector(increaseFont))
        let clearBtn = makeSmallButton(title: "清空", action: #selector(clearSubtitles))
        let openLogBtn = makeSmallButton(title: "记录", action: #selector(openTranscript))
        let quitBtn = makeSmallButton(title: "退出", action: #selector(quitApp))

        [statusDot, statusLabel, levelView, spacer, langPopup, llmButton, toggleButton, fontDownBtn, fontUpBtn, clearBtn, openLogBtn, quitBtn].forEach {
            topBar.addArrangedSubview($0)
        }

        // Divider
        let divider = NSView()
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.1).cgColor
        divider.translatesAutoresizingMaskIntoConstraints = false

        // Subtitle stack
        let subStack = NSStackView()
        subStack.orientation = .vertical
        subStack.alignment = .leading
        subStack.spacing = 4
        subStack.translatesAutoresizingMaskIntoConstraints = false

        prevSourceLabel = makeSubtitleLabel(size: fontSize - 6, weight: .regular, color: NSColor.white.withAlphaComponent(0.45), maxLines: 1)
        prevTargetLabel = makeSubtitleLabel(size: fontSize - 5, weight: .regular, color: NSColor(calibratedRed: 1.0, green: 0.92, blue: 0.65, alpha: 0.55), maxLines: 1)
        liveSourceLabel = makeSubtitleLabel(size: fontSize - 2, weight: .regular, color: NSColor.white.withAlphaComponent(0.92), maxLines: 2)
        liveTargetLabel = makeSubtitleLabel(size: fontSize + 2, weight: .semibold, color: NSColor(calibratedRed: 1.0, green: 0.94, blue: 0.58, alpha: 1.0), maxLines: 2)

        liveSourceLabel.stringValue = "等待讲座声音输入..."
        liveTargetLabel.stringValue = "点右上角「大模型」可接入 DeepSeek / OpenAI / Gemini / 通义千问等模型翻译"

        [prevSourceLabel, prevTargetLabel, liveSourceLabel, liveTargetLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            subStack.addArrangedSubview($0)
            $0.widthAnchor.constraint(equalTo: subStack.widthAnchor).isActive = true
        }

        container.addSubview(topBar)
        container.addSubview(divider)
        container.addSubview(subStack)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            topBar.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            topBar.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            divider.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            divider.heightAnchor.constraint(equalToConstant: 1),

            subStack.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 10),
            subStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            subStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            subStack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -12),
        ])

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeSmallButton(title: String, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.bezelStyle = .rounded
        btn.controlSize = .small
        btn.font = .systemFont(ofSize: 11, weight: .medium)
        return btn
    }

    private func makeSubtitleLabel(size: CGFloat, weight: NSFont.Weight, color: NSColor, maxLines: Int) -> NSTextField {
        let lbl = NSTextField(wrappingLabelWithString: "")
        lbl.font = .systemFont(ofSize: size, weight: weight)
        lbl.textColor = color
        lbl.maximumNumberOfLines = maxLines
        lbl.lineBreakMode = .byTruncatingHead
        lbl.backgroundColor = .clear
        lbl.isBezeled = false
        lbl.isEditable = false
        lbl.isSelectable = true
        return lbl
    }

    private func applyFontSizes() {
        prevSourceLabel.font = .systemFont(ofSize: max(11, fontSize - 6), weight: .regular)
        prevTargetLabel.font = .systemFont(ofSize: max(12, fontSize - 5), weight: .regular)
        liveSourceLabel.font = .systemFont(ofSize: max(13, fontSize - 2), weight: .regular)
        liveTargetLabel.font = .systemFont(ofSize: max(15, fontSize + 2), weight: .semibold)
    }

    private func requestPermissionsAndStart() {
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] micGranted in
            guard let self = self else { return }
            if !micGranted {
                DispatchQueue.main.async {
                    self.setStatus("未获得麦克风权限：请在「系统设置 → 隐私与安全性 → 麦克风」中允许 LiveSubtitles", color: .systemRed)
                }
                return
            }

            SFSpeechRecognizer.requestAuthorization { status in
                DispatchQueue.main.async {
                    switch status {
                    case .authorized:
                        self.startListening()
                    case .denied, .restricted:
                        self.setStatus("未获得语音识别权限：请在「系统设置 → 隐私与安全性 → 语音识别」中允许 LiveSubtitles", color: .systemRed)
                    case .notDetermined:
                        self.setStatus("请允许语音识别权限", color: .systemOrange)
                    @unknown default:
                        self.setStatus("语音识别权限未知状态", color: .systemOrange)
                    }
                }
            }
        }
    }

    private func setStatus(_ text: String, color: NSColor) {
        statusLabel.stringValue = text
        statusDot.layer?.backgroundColor = color.cgColor
    }

    private func startListening() {
        guard !isListening else { return }

        let pair = languagePairs[selectedPairIndex]
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: pair.speechLocale))
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            setStatus("当前语言语音识别不可用（\(pair.label)）", color: .systemRed)
            return
        }

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else {
            setStatus("未检测到可用麦克风输入设备", color: .systemRed)
            return
        }

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.requestLock.lock()
            let req = self.recognitionRequest
            self.requestLock.unlock()
            req?.append(buffer)

            let now = CACurrentMediaTime()
            if now - self.lastLevelUpdate > 0.06 {
                self.lastLevelUpdate = now
                let rms = self.computeRMS(buffer: buffer)
                DispatchQueue.main.async {
                    self.levelView.level = CGFloat(min(1.0, rms * 8.0))
                }
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            setStatus("音频引擎启动失败：\(error.localizedDescription)", color: .systemRed)
            return
        }

        isListening = true
        toggleButton.title = "暂停"
        updateListeningStatus()
        startRecognitionTask()
    }

    private func stopListening() {
        isListening = false
        generation += 1
        translateDebounceTimer?.invalidate()
        silenceCommitTimer?.invalidate()
        sessionRolloverTimer?.invalidate()

        requestLock.lock()
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        requestLock.unlock()

        recognitionTask?.cancel()
        recognitionTask = nil

        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }

        toggleButton.title = "继续"
        levelView.level = 0
        updateListeningStatus()
    }

    private func startRecognitionTask() {
        guard isListening, let recognizer = speechRecognizer else { return }

        generation += 1
        let myGen = generation

        recognitionTask?.cancel()
        recognitionTask = nil

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if #available(macOS 13.0, *) {
            req.addsPunctuation = true
        }
        req.taskHint = .dictation

        requestLock.lock()
        recognitionRequest?.endAudio()
        recognitionRequest = req
        requestLock.unlock()

        currentLiveText = ""
        lastTranslatedText = ""

        sessionRolloverTimer?.invalidate()
        sessionRolloverTimer = Timer.scheduledTimer(withTimeInterval: 48.0, repeats: false) { [weak self] _ in
            guard let self = self, self.isListening, self.generation == myGen else { return }
            self.commitCurrentAndRestart()
        }

        recognitionTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard self.isListening, self.generation == myGen else { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        self.currentLiveText = text
                        self.liveSourceLabel.stringValue = text
                        self.scheduleLiveTranslation(text: text)
                        self.resetSilenceCommitTimer(forGen: myGen)
                    }

                    if result.isFinal {
                        self.commitCurrentAndRestart()
                        return
                    }
                }

                if error != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        guard self.isListening, self.generation == myGen else { return }
                        self.commitCurrentAndRestart()
                    }
                }
            }
        }
    }

    private func resetSilenceCommitTimer(forGen gen: Int) {
        silenceCommitTimer?.invalidate()
        silenceCommitTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in
            guard let self = self, self.isListening, self.generation == gen else { return }
            if !self.currentLiveText.isEmpty {
                self.commitCurrentAndRestart()
            }
        }
    }

    private func scheduleLiveTranslation(text: String) {
        guard text != lastTranslatedText else { return }
        translateDebounceTimer?.invalidate()
        let delay: TimeInterval = translator.config.isUsable ? 0.65 : 0.35
        translateDebounceTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            let pair = languagePairs[self.selectedPairIndex]
            let snapshot = self.currentLiveText
            guard !snapshot.isEmpty, snapshot != self.lastTranslatedText else { return }
            self.lastTranslatedText = snapshot
            self.translator.translateLive(text: snapshot, pair: pair) { translated in
                guard let translated = translated else { return }
                DispatchQueue.main.async {
                    if self.currentLiveText == snapshot || !self.currentLiveText.isEmpty {
                        self.liveTargetLabel.stringValue = translated
                    }
                }
            }
        }
    }

    private func commitCurrentAndRestart() {
        silenceCommitTimer?.invalidate()
        translateDebounceTimer?.invalidate()
        sessionRolloverTimer?.invalidate()

        let committedSource = currentLiveText.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentTarget = liveTargetLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pair = languagePairs[selectedPairIndex]

        if !committedSource.isEmpty {
            prevSourceLabel.stringValue = committedSource
            if !currentTarget.isEmpty && !currentTarget.contains("点右上角「大模型」") {
                prevTargetLabel.stringValue = currentTarget
            }
            translator.translateFinal(text: committedSource, pair: pair) { [weak self] finalTrans in
                guard let self = self else { return }
                let resolved = (finalTrans?.isEmpty == false) ? finalTrans! : currentTarget
                self.translator.recordHistory(source: committedSource, target: resolved)
                DispatchQueue.main.async {
                    if self.prevSourceLabel.stringValue == committedSource {
                        self.prevTargetLabel.stringValue = resolved
                    }
                }
                self.appendTranscript(source: committedSource, target: resolved)
            }
        }

        if isListening {
            startRecognitionTask()
        }
    }

    private func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        let samples = channelData[0]
        var sum: Float = 0
        for i in 0..<frames {
            let s = samples[i]
            sum += s * s
        }
        return sqrt(sum / Float(frames))
    }

    @objc private func openLLMSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(translator: translator) { [weak self] newCfg in
                guard let self = self else { return }
                self.translator.config = newCfg
                self.updateListeningStatus()
            }
        }
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func toggleListening() {
        if isListening {
            stopListening()
        } else {
            startListening()
        }
    }

    @objc private func languageChanged() {
        selectedPairIndex = langPopup.indexOfSelectedItem
        translator.clearHistory()
        if isListening {
            stopListening()
            startListening()
        }
    }

    @objc private func decreaseFont() {
        fontSize = max(14, fontSize - 2)
        applyFontSizes()
    }

    @objc private func increaseFont() {
        fontSize = min(34, fontSize + 2)
        applyFontSizes()
    }

    @objc private func clearSubtitles() {
        prevSourceLabel.stringValue = ""
        prevTargetLabel.stringValue = ""
        liveSourceLabel.stringValue = ""
        liveTargetLabel.stringValue = ""
        currentLiveText = ""
        lastTranslatedText = ""
        translator.clearHistory()
    }

    @objc private func openTranscript() {
        if let url = transcriptURL {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quitApp() {
        stopListening()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
