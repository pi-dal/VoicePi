import Foundation
import VoicePiCore

// MARK: - Root Navigation Tabs

public enum VoicePiAppTab: String, CaseIterable, VoicePiTabItem {
    case session
    case profiles
    case history
    case settings

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .session: return "会话"
        case .profiles: return "模板"
        case .history: return "记录"
        case .settings: return "设置"
        }
    }

    public var systemImage: String {
        switch self {
        case .session: return "waveform.circle"
        case .profiles: return "square.stack.3d.up"
        case .history: return "clock"
        case .settings: return "slider.horizontal.3"
        }
    }

    public var activeSystemImage: String {
        switch self {
        case .session: return "waveform.circle.fill"
        case .profiles: return "square.stack.3d.up.fill"
        case .history: return "clock.fill"
        case .settings: return "slider.horizontal.3"
        }
    }
}

// MARK: - Provider & Preference Presentation Metadata

public extension ASRProvider {
    var shortTitle: String {
        switch self {
        case .aliyun: return "阿里云实时"
        case .volcengine: return "火山引擎"
        case .openAICompatible: return "OpenAI"
        }
    }

    var pipelineLabel: String {
        switch self {
        case .aliyun: return "阿里云实时 ASR"
        case .volcengine: return "火山实时 ASR"
        case .openAICompatible: return "OpenAI 批量 ASR"
        }
    }

    var streamingDescription: String {
        switch self {
        case .aliyun: return "DashScope · 流式边说边出字"
        case .volcengine: return "火山大模型 · 流式边说边出字"
        case .openAICompatible: return "OpenAI Compatible · 批量兜底转写"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .aliyun: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .volcengine: return "wss://openspeech.bytedance.com/api/v3/sauc/bigmodel"
        case .openAICompatible: return "https://api.openai.com"
        }
    }

    var defaultModel: String {
        switch self {
        case .aliyun: return "fun-asr-realtime"
        case .volcengine: return "bigmodel"
        case .openAICompatible: return "gpt-4o-mini-transcribe"
        }
    }
}

public extension WarmSessionIdleTimeout {
    var chineseTitle: String {
        switch self {
        case .fiveMinutes: return "5 分钟"
        case .fifteenMinutes: return "15 分钟"
        case .thirtyMinutes: return "30 分钟"
        }
    }
}

public extension GreekLayoutStyle {
    var chineseTitle: String {
        switch self {
        case .phoneticQWERTY: return "音译 QWERTY"
        case .alphabetical: return "字母表顺序"
        }
    }
}

// MARK: - Heatmap & Permission Diagnostics Models

public struct DailyActivityBucket: Identifiable, Equatable, Sendable {
    public let id: String
    public let date: Date
    public let count: Int
    public let intensityLevel: Int // 0...4

    public init(id: String, date: Date, count: Int, intensityLevel: Int) {
        self.id = id
        self.date = date
        self.count = max(0, count)
        self.intensityLevel = min(max(intensityLevel, 0), 4)
    }
}

public enum MicrophonePermissionStatus: Equatable, Sendable {
    case granted
    case denied
    case undetermined

    public var label: String {
        switch self {
        case .granted: return "已授权"
        case .denied: return "已拒绝"
        case .undetermined: return "未申请"
        }
    }
}

public struct PermissionDiagnostics: Equatable, Sendable {
    public var microphone: MicrophonePermissionStatus = .undetermined
    public var keyboardEnabled: Bool = false
    public var liveActivitiesEnabled: Bool = true

    public var healthyCount: Int {
        (microphone == .granted ? 1 : 0)
            + (keyboardEnabled ? 1 : 0)
            + (liveActivitiesEnabled ? 1 : 0)
    }

    public var totalCount: Int { 3 }

    public var summaryLabel: String {
        healthyCount == totalCount ? "3/3 正常" : "\(healthyCount)/\(totalCount) 已就绪"
    }
}

// MARK: - DEBUG Simulator QA Fixtures

#if DEBUG
enum AppDemoFixtures {
    struct SeedBundle {
        let config: VoicePiSharedConfig
        let historyEntries: [HistoryEntry]
        let buckets: [DailyActivityBucket]
        let learnedPhraseCount: Int
    }

    static func makeRealisticSeed(now: Date = Date()) -> SeedBundle {
        let p1 = PromptProfile(
            id: "demo-daily",
            title: "日常润色",
            promptBody: "去口头禅与停顿，保留自然中文语序",
            isDefault: true
        )
        let p2 = PromptProfile(
            id: "demo-wechat",
            title: "微信口语",
            promptBody: "短句直白、轻松聊天语气，不加书面句号"
        )
        let p3 = PromptProfile(
            id: "demo-academic",
            title: "中译英 · 学术表达",
            promptBody: "中文口述转写为地道英文科研表达"
        )
        let p4 = PromptProfile(
            id: "demo-code",
            title: "代码与公式口述",
            promptBody: "保留驼峰标识与希腊字母（α, λ, σ, Δ）"
        )
        let p5 = PromptProfile(
            id: "demo-meeting",
            title: "会议纪要要点",
            promptBody: "自动提炼结论、负责人与行动项列表"
        )
        let p6 = PromptProfile(
            id: "demo-email",
            title: "邮件礼貌回复",
            promptBody: "把口语想法改写为克制的双语邮件正文"
        )
        let p7 = PromptProfile(
            id: "demo-doc",
            title: "技术文档润色",
            promptBody: "保持专业术语准确，突出架构边界与接口约束"
        )

        let config = VoicePiSharedConfig(
            profiles: [p1, p2, p3, p4, p5, p6, p7],
            keyboardActiveProfileIDs: [p1.id, p2.id, p3.id, p4.id, nil],
            selectedKeyboardActiveIndex: 0,
            asrConfig: ASRConfig(
                provider: .aliyun,
                baseURL: ASRProvider.aliyun.defaultBaseURL,
                apiKey: "sk-demo-voicepi-9f4a",
                model: "paraformer-realtime-v2"
            ),
            refinementConfig: RefinementConfig(
                provider: "openai",
                baseURL: "https://api.openai.com",
                apiKey: "sk-demo-refine-7c2b",
                model: "gpt-4o-mini",
                enabled: true
            ),
            usageStats: UsageStats(
                commitCount: 248,
                recordingCount: 248,
                totalAudioSeconds: 34 * 60
            ),
            warmSession: WarmSessionSettings(
                idleTimeout: .fifteenMinutes,
                allowBluetoothHFP: false,
                showLiveActivity: true
            ),
            keyboardPreferences: KeyboardTypingPreferences(
                greekLayoutStyle: .phoneticQWERTY,
                lexiconBoostingEnabled: true,
                hapticsEnabled: true,
                autoRevertGreekAfterSingleChar: false
            )
        )

        let entries = [
            HistoryEntry(
                text: "帮我把明天的评审改到下午三点，材料我已经同步到飞书文档了。",
                createdAt: now.addingTimeInterval(-90),
                recordingDurationMilliseconds: 1800
            ),
            HistoryEntry(
                text: "先验方差 σ² = 0.05，步长 η 在第 4 轮收敛，误差 δ ≤ 10⁻³。",
                createdAt: now.addingTimeInterval(-720),
                recordingDurationMilliseconds: 2400
            ),
            HistoryEntry(
                text: "Let's finalize the zero-hop warm session contract and benchmark the latency delta before TestFlight.",
                createdAt: now.addingTimeInterval(-3600),
                recordingDurationMilliseconds: 3100
            ),
            HistoryEntry(
                text: "后台保活默认走机身麦克风，听歌时 AirPods 保持 A2DP 高清立体声。",
                createdAt: now.addingTimeInterval(-9200),
                recordingDurationMilliseconds: 2200
            ),
        ]

        let demoCounts = [
            6, 12, 8, 21, 14, 0, 7, 19, 28, 13,
            15, 22, 16, 29, 20, 9, 14, 24, 30, 26,
        ]
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)
        let buckets = demoCounts.enumerated().map { idx, count in
            let offset = -(19 - idx)
            let day = calendar.date(byAdding: .day, value: offset, to: todayStart) ?? now
            let level: Int
            switch count {
            case 0: level = 0
            case 1...9: level = 1
            case 10...16: level = 2
            case 17...24: level = 3
            default: level = 4
            }
            return DailyActivityBucket(id: "demo-day-\(idx)", date: day, count: count, intensityLevel: level)
        }

        return SeedBundle(
            config: config,
            historyEntries: entries,
            buckets: buckets,
            learnedPhraseCount: 128
        )
    }
}
#endif
