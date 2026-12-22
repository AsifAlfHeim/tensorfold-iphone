import Foundation

public enum AlenaDemoCluster {
  public static let rdmaTelemetry = RDMAClusterTelemetry(
    clusterNodeId: "node_rdma", subnet: "10.77.77.x", tb5LinkState: .connected,
    tb5BandwidthGbps: 80, combinedTotalMemoryGB: 100, combinedUsedMemoryGB: 62.4,
    combinedFreeMemoryGB: 37.6, studioMemoryUsedGB: 22.4, studioMemoryTotalGB: 36,
    m5ProMemoryUsedGB: 40, m5ProMemoryTotalGB: 64, loadedModelId: "deepseek-r1-70b-mlx-q4",
    tokensPerSec: 28.4, autoUnloadRemainingSeconds: 840, exclusiveLeaseSessionId: "sess_01",
    lockedPeerNodeIds: ["node_studio", "node_m5pro"],
    updatedAt: Date(timeIntervalSince1970: 1_797_886_800))

  public static func gamingFlagStatus(active: Bool = false) -> GamingFlagStatus {
    .init(
      active: active, source: .manual, pausedJobIds: active ? ["job_aurora"] : [],
      bannerText: active ? "Gaming on ROGSTER. Media Forge paused." : nil,
      updatedAt: Date(timeIntervalSince1970: 1_797_886_800))
  }

  public static func makeDefaultSnapshot(gamingFlag: Bool = false) -> AlenaClusterSnapshot {
    let date = Date(timeIntervalSince1970: 1_797_886_800)
    let studio = "node_studio"
    let pro = "node_m5pro"
    let gpu = "node_rogster"
    let rdma = "node_rdma"
    let app = "sess_01"
    let media = "sess_02"
    let codex = "eng_codex_plus"
    let brain = AlenaModelDescriptor(
      id: "qwen3-32b-q4", name: "Qwen3 32B Q4", memoryGB: 20,
      capabilities: [.chat, .reasoning, .code])
    let small = AlenaModelDescriptor(
      id: "qwen4-mini", name: "Qwen4 Mini", memoryGB: 3, capabilities: [.chat, .code])
    let flux = AlenaModelDescriptor(
      id: "flux-schnell", name: "FLUX Schnell", memoryGB: 8, capabilities: [.image])
    let nodes: [AlenaComputeNode] = [
      .init(
        id: studio, name: "Mac Studio M5 Max", kind: .macStudio, totalMemoryGB: 36,
        freeMemoryGB: 14, rdmaLinkActive: true, loadedModelId: brain.id,
        availableModels: [brain, flux, small], autoUnloadIdleMinutes: 30, activeLeaseSessionId: app),
      .init(
        id: pro, name: "16″ MacBook Pro M5 Pro", kind: .macBookPro, totalMemoryGB: 64,
        freeMemoryGB: 55, rdmaLinkActive: true,
        availableModels: [
          brain, flux,
          .init(id: "qwen-vl", name: "Qwen VL", memoryGB: 12, capabilities: [.vision, .chat]),
        ]),
      .init(
        id: rdma, name: "TB5 RDMA Cluster", kind: .rdmaCluster, totalMemoryGB: 100,
        freeMemoryGB: 69, rdmaLinkActive: true,
        availableModels: [
          .init(
            id: "deepseek-r1-70b-mlx-q4", name: "DeepSeek R1 70B", memoryGB: 46,
            capabilities: [.reasoning, .code])
        ]),
      .init(
        id: gpu, name: "ROGSTER · RTX 4070 Super", kind: .pcGpu, totalMemoryGB: 12, freeMemoryGB: 4,
        gamingFlag: gamingFlag, loadedModelId: flux.id,
        availableModels: [
          flux, .init(id: "wan", name: "Wan Video", memoryGB: 10, capabilities: [.video]),
          .init(id: "musicgen", name: "MusicGen", memoryGB: 4, capabilities: [.audio]),
        ], autoUnloadIdleMinutes: 10, activeLeaseSessionId: media),
      .init(
        id: "node_m1", name: "13″ M1 MacBook Pro · Hub", kind: .hub, totalMemoryGB: 8,
        freeMemoryGB: 4, availableModels: [small]),
      .init(
        id: "node_ipad", name: "13″ iPad Pro M4", kind: .ipad, totalMemoryGB: 8, freeMemoryGB: 5,
        availableModels: [small]),
      .init(
        id: "node_duo", name: "iPhone Duo", kind: .iphoneDuo, totalMemoryGB: 8, freeMemoryGB: 4,
        availableModels: [small]),
    ]
    let catalog = [
      ("codex_plus", "ChatGPT Codex (Plus)", "OpenAI", "codex"),
      ("codex_biz1", "ChatGPT Codex (biz1)", "OpenAI", "codex"),
      ("codex_biz2", "ChatGPT Codex (biz2)", "OpenAI", "codex"),
      ("claude_code", "Claude Code", "Anthropic", "claude-sonnet"),
      ("deepseek_flash", "DeepSeek", "DeepSeek", "deepseek-flash"),
      ("agy", "Gemini Antigravity", "Google", "agy"),
      ("grok_build", "Grok / Grok Bot / Grok Build", "xAI", "grok"),
    ]
    let engines = catalog.enumerated().map { i, item in
      let peak = i == 4 && DeepSeekPeakSchedule.isChinaPeakHours(at: date)
      return AlenaCloudEngine(
        id: "eng_" + item.0, name: item.1, provider: item.2, defaultModel: item.3,
        availability: i == 0 ? .busy : (peak ? .peakHours : .free),
        busySessionId: i == 0 ? app : nil, weeklyQuotaPercentUsed: Double(15 + i * 9),
        resetAt: date.addingTimeInterval(86400), chinaPeakActive: peak)
    }
    let daily = "preset_daily_brain"
    let heavy = "preset_rdma"
    let council = "preset_rdma_council"
    let forge = "preset_media"
    let draft = AlenaPresetStep(
      id: "draft", roleLabel: "Draft", targetNodeId: studio, capability: .chat)
    let review = AlenaPresetStep(
      id: "review", roleLabel: "Critique", targetEngineId: codex, capability: .code)
    let presets: [AlenaPreset] = [
      .init(
        id: daily, name: "Daily Brain", summary: "Private answers on Studio",
        executionKind: .single, steps: [draft], requiresLocalOnlySafe: true),
      .init(
        id: heavy, name: "RDMA Heavy Reasoning", summary: "Pool both Macs for large models",
        executionKind: .single,
        steps: [
          .init(id: "reason", roleLabel: "Reason", targetNodeId: rdma, capability: .reasoning)
        ], requiresLocalOnlySafe: true),
      .init(
        id: council, name: "Draft → Critique → Synthesize Council",
        summary: "Review local drafts with Codex", executionKind: .pipeline,
        steps: [
          draft, review,
          .init(id: "merge", roleLabel: "Synthesize", targetNodeId: studio, capability: .reasoning),
        ]),
      .init(
        id: forge, name: "Parallel Media Forge", summary: "Render a poster, motion and sound",
        executionKind: .parallelMultimodal,
        steps: [AlenaModelCapability.image, .video, .audio].map {
          .init(
            id: $0.rawValue, roleLabel: $0.rawValue.capitalized, targetNodeId: gpu, capability: $0)
        }, requiresLocalOnlySafe: true),
      .init(
        id: "preset_race", name: "Side-by-Side Race", summary: "Compare Studio with Codex",
        executionKind: .race, steps: [draft, review]),
    ]
    let blueprints: [AlenaSessionBlueprint] = [
      .init(
        id: "bp_app_sprint", name: "App Sprint", summary: "Build and review a feature",
        iconName: "hammer", presetId: council, nodeIds: [studio], engineIds: [codex]),
      .init(
        id: "bp_media", name: "Media Lab", summary: "Create a launch reel", iconName: "film",
        presetId: forge, nodeIds: [gpu]),
      .init(
        id: "bp_private", name: "Private Think", summary: "Keep prompts on Studio",
        iconName: "lock", presetId: daily, localOnly: true, nodeIds: [studio]),
      .init(
        id: "bp_rdma", name: "RDMA Deep Council", summary: "Reason across two Macs",
        iconName: "network", presetId: heavy, nodeIds: [rdma]),
    ]
    let sessions: [AlenaSession] = [
      .init(
        id: app, title: "App Sprint: Alena MultiLLM", presetId: council,
        blueprintId: "bp_app_sprint", activeLeafMessageId: "msg_03", selectedNodeIds: [studio],
        selectedEngineIds: [codex],
        companionRoles: ["iphone-duo": .controller, "ipad-pro-13": .stage], createdAt: date,
        updatedAt: date),
      .init(
        id: media, title: "Northern lights launch reel", status: .paused, presetId: forge,
        blueprintId: "bp_media", activeLeafMessageId: "msg_05", selectedNodeIds: [gpu],
        createdAt: date, updatedAt: date),
    ]
    let origin = AlenaProvenance(
      nodeId: studio, nodeName: nodes[0].name, modelId: brain.id, presetId: council,
      injectedMemoryIds: ["mem_01"], tokensPerSec: 64.2, latencyMs: 310)
    let messages: [AlenaMessageNode] = [
      .init(
        id: "msg_01", sessionId: app, role: .user,
        blocks: [.init(id: "b1", kind: .text, text: "Keep my place when I unfold Duo.")],
        createdAt: date),
      .init(
        id: "msg_02", sessionId: app, parentId: "msg_01", role: .assistant,
        branchLabel: "Studio draft",
        blocks: [
          .init(id: "b2", kind: .thinking, text: "Compare scroll anchors across layouts."),
          .init(
            id: "b3", kind: .text, text: "Save the visible message ID before the layout changes."),
        ], provenance: origin, createdAt: date),
      .init(
        id: "msg_03", sessionId: app, parentId: "msg_01", role: .assistant,
        branchLabel: "Codex review",
        blocks: [
          .init(id: "b4", kind: .codeDiff, text: "- scrollToBottom()\n+ restore(anchor)"),
          .init(
            id: "b5", kind: .toolCall,
            toolCall: .init(
              id: "tc_01", toolName: "shell.run", summary: "Run swift test on Mac Studio",
              argumentsJson: #"{"cmd":"swift test"}"#)),
        ],
        provenance: .init(
          modelId: "codex", presetId: council, engineId: codex, tokensPerSec: 48, latencyMs: 430),
        createdAt: date),
    ]
    func mediaURL(_ name: String) -> String? {
      Bundle.module.url(forResource: name, withExtension: nil)?.absoluteString
    }
    let renders: [AlenaMessageNode] = [
      .init(
        id: "msg_04", sessionId: media, role: .user,
        blocks: [
          .init(
            id: "b6", kind: .text, text: "Animate an aurora over the fjord with a quiet synth bed.")
        ], createdAt: date),
      .init(
        id: "msg_05", sessionId: media, parentId: "msg_04", role: .assistant, branchLabel: "Aurora",
        blocks: [
          .init(
            id: "b7", artifactId: "art_01", kind: .image, mimeType: "image/png", sourceNodeId: gpu,
            sourceNodeUrl: mediaURL("sky.png"),
            previewUrl: mediaURL("sky.png"), progress: 1),
          .init(
            id: "b8", artifactId: "art_02", kind: .video, mimeType: "video/mp4", sourceNodeId: gpu,
            sourceNodeUrl: mediaURL("sky.mp4"), previewUrl: mediaURL("sky.png"),
            progress: 1),
          .init(
            id: "b9", artifactId: "art_03", kind: .audio, mimeType: "audio/mpeg", sourceNodeId: gpu,
            sourceNodeUrl: mediaURL("bed.mp3"), progress: 1),
        ],
        provenance: .init(
          nodeId: gpu, nodeName: "ROGSTER", modelId: flux.id, presetId: forge, latencyMs: 820),
        createdAt: date),
    ]
    return .init(
      nodes: nodes, engines: engines, sessions: sessions,
      messagesBySession: [app: messages, media: renders], presets: presets, blueprints: blueprints,
      memories: [
        .init(
          id: "mem_01", scope: .appDev, content: "Preserve the reading anchor on Duo fold changes.",
          sourceMessageId: "msg_01", pinned: true, createdAt: date, updatedAt: date),
        .init(
          id: "mem_02", scope: .project, content: "Use ROGSTER for video while gaming is off.",
          confidence: 0.92, createdAt: date, updatedAt: date),
      ],
      styleProfile: .init(
        brevity: .concise, directness: 0.85, preferTables: true, preferCodeFirst: true,
        toneNotes: ["Lead with the patch"], updatedAt: date),
      suggestions: [
        .init(
          id: "s1", title: "Review fold transitions",
          summary: "Compare the anchor fix across four postures.", sessionId: app,
          actionPresetId: council, createdAt: date),
        .init(
          id: "s2", title: "Finish the aurora reel", summary: "Resume the paused video render.",
          sessionId: media, actionPresetId: forge, createdAt: date),
      ],
      ledgers: [
        app: .init(
          sessionId: app, inputTokens: 800, outputTokens: 400, avgTokensPerSec: 56.1,
          estimatedCostUsd: 0.02,
          byParticipant: [
            studio: .init(inputTokens: 400, outputTokens: 200, avgTokensPerSec: 64.2),
            codex: .init(
              inputTokens: 400, outputTokens: 200, avgTokensPerSec: 48, estimatedCostUsd: 0.02),
          ]),
        media: .init(
          sessionId: media, inputTokens: 60, mediaRenderSeconds: 32,
          byParticipant: [gpu: .init(inputTokens: 60, mediaRenderSeconds: 32)]),
      ])
  }
}
