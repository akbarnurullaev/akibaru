import XCTest
@testable import SharedKit

final class SharedKitTests: XCTestCase {

    // MARK: - PairingPayload URL Round-Trip

    func testPairingPayloadURLRoundTrip() {
        let payload = PairingPayload(
            host: "100.64.12.34",
            port: 9847,
            token: "tok_abc123+XYZ/=",
            hostName: "Alice's MacBook Pro"
        )

        guard let url = payload.pairingURL else {
            return XCTFail("Expected valid pairingURL")
        }

        XCTAssertEqual(url.scheme, "akibaru")
        XCTAssertEqual(url.host, "pair")

        let decoded = PairingPayload(url: url)
        XCTAssertEqual(decoded, payload)

        let decodedFromString = PairingPayload(urlString: url.absoluteString)
        XCTAssertEqual(decodedFromString, payload)

        XCTAssertEqual(payload.webSocketURL?.absoluteString, "ws://100.64.12.34:9847")
    }

    func testPairingPayloadDefaultPortAndFallbackHostName() {
        let urlString = "akibaru://pair?host=100.100.1.5&token=secret123"
        let decoded = PairingPayload(urlString: urlString)

        XCTAssertEqual(decoded?.host, "100.100.1.5")
        XCTAssertEqual(decoded?.port, PairingPayload.defaultPort)
        XCTAssertEqual(decoded?.token, "secret123")
        XCTAssertEqual(decoded?.hostName, "100.100.1.5")
    }

    func testPairingPayloadRejectsInvalidURLs() {
        XCTAssertNil(PairingPayload(urlString: "https://pair?host=1.2.3.4&token=abc"))
        XCTAssertNil(PairingPayload(urlString: "akibaru://other?host=1.2.3.4&token=abc"))
        XCTAssertNil(PairingPayload(urlString: "akibaru://pair?host=1.2.3.4"))
        XCTAssertNil(PairingPayload(urlString: "akibaru://pair?token=abc"))
        XCTAssertNil(PairingPayload(urlString: "akibaru://pair?host=1.2.3.4&token=abc&port=99999"))
        XCTAssertNil(PairingPayload(urlString: "akibaru://pair?host=1.2.3.4&token=abc&port=notaport"))
    }

    // MARK: - Presets & Status

    func testAgentPresetCommands() {
        XCTAssertEqual(AgentPreset.codex.command, "codex")
        XCTAssertEqual(AgentPreset.antigravity.command, "agy")
        XCTAssertEqual(AgentPreset.shell.command, "zsh")

        XCTAssertEqual(AgentPreset.allCases.count, 3)
    }

    func testAgentStatusNeedsAttention() {
        XCTAssertTrue(AgentStatus.waitingForInput.needsAttention)
        XCTAssertTrue(AgentStatus.done.needsAttention)
        XCTAssertTrue(AgentStatus.error.needsAttention)
        XCTAssertFalse(AgentStatus.running.needsAttention)
        XCTAssertFalse(AgentStatus.idle.needsAttention)
    }

    // MARK: - ClientMessage JSON Round-Trips

    func testAllClientMessagesRoundTrip() throws {
        let rawBytes = Data([0x1B, 0x5B, 0x41, 0x00, 0xFF, 0x03]) // ESC[A + NUL + 0xFF + Ctrl-C
        let messages: [ClientMessage] = [
            .auth(token: "bearer-secret-token"),
            .listSessions,
            .createSession(name: "codex-api", preset: .codex, workingDirectory: "/Users/dev/project"),
            .createSession(name: nil, preset: .antigravity, workingDirectory: nil),
            .killSession(sessionName: "codex-api"),
            .attachSession(sessionName: "codex-api", cols: 120, rows: 40),
            .detachSession(sessionName: "codex-api"),
            .ptyInput(sessionName: "codex-api", data: rawBytes),
            .ptyResize(sessionName: "codex-api", cols: 90, rows: 32),
            .registerAPNsToken(deviceToken: "deadbeef0123456789", isSandbox: true),
            .ping
        ]

        for message in messages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeClientMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }
    }

    // MARK: - ServerMessage JSON Round-Trips

    func testAllServerMessagesRoundTrip() throws {
        // Use whole-second timestamp because ISO-8601 omits sub-second fractional digits by default.
        let timestamp = Date(timeIntervalSince1970: 1_733_512_800)

        let session = TmuxSession(
            id: "agy-main",
            name: "agy-main",
            preset: .antigravity,
            workingDirectory: "/Users/dev/akibaru",
            status: .waitingForInput,
            lastPromptSnippet: "Allow command `swift test`? [y/N]",
            updatedAt: timestamp,
            cols: 100,
            rows: 36
        )

        let event = InboxEvent(
            id: "evt-001",
            sessionName: "agy-main",
            status: .waitingForInput,
            title: "Antigravity needs approval",
            snippet: "Allow command `swift test`? [y/N]",
            timestamp: timestamp
        )

        let ansiOutput = Data("\u{1B}[32mPASS\u{1B}[0m \u{07}\r\n".utf8) + Data([0x00, 0xFE, 0xFF])

        let messages: [ServerMessage] = [
            .authOK(hostName: "Studio Mac", version: AkibaruProtocol.version),
            .authError(reason: "Invalid bearer token"),
            .sessionList([session]),
            .sessionCreated(session),
            .sessionRemoved("agy-main"),
            .ptyOutput(sessionName: "agy-main", data: ansiOutput),
            .inboxUpdate(event),
            .pong,
            .error(message: "Session not found")
        ]

        for message in messages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeServerMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }
    }

    // MARK: - Binary / Base64 PTY Data Encoding

    func testPTYOutputEncodesDataAsBase64InJSON() throws {
        let binaryPayload = Data([0x1B, 0x5B, 0x33, 0x31, 0x6D, 0x00, 0x80, 0xFF])
        let message = ServerMessage.ptyOutput(sessionName: "zsh-1", data: binaryPayload)

        let jsonData = try ProtocolCodec.encode(message)
        let jsonObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
        )

        XCTAssertEqual(jsonObject["type"] as? String, "ptyOutput")
        XCTAssertEqual(jsonObject["sessionName"] as? String, "zsh-1")
        XCTAssertEqual(jsonObject["data"] as? String, binaryPayload.base64EncodedString())

        let decoded = try ProtocolCodec.decodeServerMessage(from: jsonData)
        XCTAssertEqual(decoded, message)
    }

    // MARK: - APNsPayloadKeys

    func testAPNsPayloadKeyExtraction() {
        let userInfo: [AnyHashable: Any] = [
            APNsPayloadKeys.sessionName: "codex-refactor",
            APNsPayloadKeys.eventType: AgentStatus.waitingForInput.rawValue,
            APNsPayloadKeys.eventId: "evt-42",
            APNsPayloadKeys.hostName: "MacBook Pro",
            APNsPayloadKeys.snippet: "Approve edit?"
        ]

        XCTAssertEqual(APNsPayloadKeys.sessionName, "akibaruSessionName")
        XCTAssertEqual(APNsPayloadKeys.eventType, "akibaruEventType")
        XCTAssertEqual(APNsPayloadKeys.extractSessionName(from: userInfo), "codex-refactor")
        XCTAssertEqual(APNsPayloadKeys.extractEventType(from: userInfo), .waitingForInput)
        XCTAssertNil(APNsPayloadKeys.extractSessionName(from: [:]))
        XCTAssertNil(APNsPayloadKeys.extractEventType(from: [APNsPayloadKeys.eventType: "unknown"]))
    }

    // MARK: - Phase 2: Screen Streaming & Remote Input Models

    func testScreenTargetsAndStreamConfigRoundTrip() throws {
        let display = ScreenTarget.display(id: 1, name: "Built-in Retina Display", width: 3024, height: 1964, isMain: true)
        let window = ScreenTarget.window(
            id: 42,
            title: "Akibaru — Antigravity",
            appName: "Antigravity",
            bundleId: "com.google.antigravity",
            width: 1440,
            height: 900
        )

        XCTAssertEqual(display.id, "display-1")
        XCTAssertEqual(display.targetId, 1)
        XCTAssertEqual(display.kind, .display)
        XCTAssertEqual(window.id, "window-42")
        XCTAssertEqual(window.targetId, 42)
        XCTAssertEqual(window.kind, .window)

        let config = ScreenStreamConfig(targetId: 42, targetKind: .window)
        XCTAssertEqual(config.maxWidth, 1280)
        XCTAssertEqual(config.fps, 30)
        XCTAssertEqual(config.bitrateKbps, 2500)

        let targetsMessage = ServerMessage.screenTargets([display, window])
        let encodedTargets = try ProtocolCodec.encode(targetsMessage)
        XCTAssertEqual(try ProtocolCodec.decodeServerMessage(from: encodedTargets), targetsMessage)

        let startMessage = ClientMessage.startScreenStream(config)
        let encodedStart = try ProtocolCodec.encode(startMessage)
        XCTAssertEqual(try ProtocolCodec.decodeClientMessage(from: encodedStart), startMessage)
    }

    func testScreenFramePacketAndControlMessagesRoundTrip() throws {
        let sps = Data([0x67, 0x64, 0x00, 0x28, 0xAC, 0xD9])
        let pps = Data([0x68, 0xEB, 0xE3, 0xCB, 0x22, 0xC0])
        // 4-byte big-endian AVCC length prefix (0x00000004) + 4-byte IDR slice payload
        let avcc = Data([0x00, 0x00, 0x00, 0x04, 0x65, 0x88, 0x84, 0x00])

        let keyframe = ScreenFramePacket(
            targetId: 1,
            timestampUs: 1_234_567,
            isKeyframe: true,
            width: 1280,
            height: 800,
            sps: sps,
            pps: pps,
            avccData: avcc
        )
        let deltaFrame = ScreenFramePacket(
            targetId: 1,
            timestampUs: 1_267_900,
            isKeyframe: false,
            width: 1280,
            height: 800,
            avccData: Data([0x00, 0x00, 0x00, 0x02, 0x41, 0x9A])
        )

        let serverMessages: [ServerMessage] = [
            .screenStreamStarted(targetId: 1, width: 1280, height: 800),
            .screenFrame(keyframe),
            .screenFrame(deltaFrame),
            .screenStreamStopped(reason: "Window closed"),
            .screenStreamStopped(reason: nil)
        ]

        for message in serverMessages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeServerMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }

        let clientControlMessages: [ClientMessage] = [
            .listScreenTargets,
            .requestKeyframe,
            .stopScreenStream
        ]
        for message in clientControlMessages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeClientMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }
    }

    func testAllRemoteInputEventsRoundTrip() throws {
        let events: [RemoteInputEvent] = [
            .mouseMove(dx: 12.5, dy: -4.25),
            .mouseMoveAbsolute(nx: 0.5, ny: 0.75),
            .mouseClick(button: .left, count: 1),
            .mouseClick(button: .right, count: 2),
            .mouseDown(button: .middle),
            .mouseUp(button: .left),
            .scroll(dx: -3.0, dy: 18.5),
            .keyPress(keyCode: 8, modifiers: [.command, .shift]),
            .keyPress(keyCode: 36, modifiers: []),
            .textInput("Hello, Akibaru! 🚀")
        ]

        for event in events {
            let message = ClientMessage.remoteInput(event)
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeClientMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(event)")
        }
    }

    // MARK: - Phase 3: File Uploads, Manual Clipboard Sync & Actionable APNs

    func testFileUploadMessagesRoundTrip() throws {
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0xFF])
        let upload = ClientMessage.uploadFile(
            sessionName: "codex-main",
            fileName: "screenshot.png",
            mimeType: "image/png",
            data: pngHeader,
            insertPathIntoTerminal: true
        )

        let encodedUpload = try ProtocolCodec.encode(upload)
        let decodedUpload = try ProtocolCodec.decodeClientMessage(from: encodedUpload)
        XCTAssertEqual(decodedUpload, upload)

        let jsonObject = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedUpload) as? [String: Any])
        XCTAssertEqual(jsonObject["type"] as? String, "uploadFile")
        XCTAssertEqual(jsonObject["data"] as? String, pngHeader.base64EncodedString())

        let uploaded = ServerMessage.fileUploaded(
            sessionName: "codex-main",
            remotePath: "/tmp/akibaru-uploads/1733512800_screenshot.png",
            insertedIntoTerminal: true
        )
        let encodedUploaded = try ProtocolCodec.encode(uploaded)
        let decodedUploaded = try ProtocolCodec.decodeServerMessage(from: encodedUploaded)
        XCTAssertEqual(decodedUploaded, uploaded)
    }

    func testClipboardMessagesRoundTrip() throws {
        let clientMessages: [ClientMessage] = [
            .getClipboard,
            .setClipboard(text: "swift test --filter SharedKitTests")
        ]

        for message in clientMessages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeClientMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }

        let serverMessages: [ServerMessage] = [
            .clipboardContent(text: "Copied from Mac"),
            .clipboardContent(text: nil)
        ]

        for message in serverMessages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeServerMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }
    }

    func testActionableAPNsConstants() {
        XCTAssertEqual(APNsNotificationCategory.agentPrompt, "AKIBARU_AGENT_PROMPT")
        XCTAssertEqual(APNsActionIdentifier.approve, "AKIBARU_APPROVE")
        XCTAssertEqual(APNsActionIdentifier.deny, "AKIBARU_DENY")
        XCTAssertEqual(APNsActionIdentifier.reply, "AKIBARU_REPLY")
    }

    // MARK: - Phase 4: Spaces, Kanban & Mini-Loom

    func testKanbanColumnMapping() {
        XCTAssertEqual(KanbanColumn.column(for: .waitingForInput), .needsYou)
        XCTAssertEqual(KanbanColumn.column(for: .error), .needsYou)
        XCTAssertEqual(KanbanColumn.column(for: .running), .working)
        XCTAssertEqual(KanbanColumn.column(for: .done), .done)
        XCTAssertEqual(KanbanColumn.column(for: .idle), .done)

        XCTAssertEqual(KanbanColumn.needsYou.displayName, "Needs You")
        XCTAssertEqual(KanbanColumn.working.displayName, "Working")
        XCTAssertEqual(KanbanColumn.done.displayName, "Done")
    }

    func testAgentSpaceGroupingAndSorting() {
        let now = Date(timeIntervalSince1970: 1_733_512_800)
        let sessions: [TmuxSession] = [
            TmuxSession(name: "zeta-1", workingDirectory: "/Users/dev/zeta/", status: .waitingForInput, updatedAt: now),
            TmuxSession(name: "alpha-1", workingDirectory: "/Users/dev/alpha", status: .running, updatedAt: now),
            TmuxSession(name: "alpha-2", workingDirectory: "/Users/dev/alpha/", status: .idle, updatedAt: now.addingTimeInterval(-60)),
            TmuxSession(name: "misc-1", workingDirectory: "", status: .done, updatedAt: now)
        ]

        let spaces = AgentSpace.group(sessions)
        XCTAssertEqual(spaces.count, 3)

        // Spaces with needsAttention (zeta, misc) come first, sorted alphabetically: General, zeta, then alpha
        XCTAssertEqual(spaces.map(\.name), ["General", "zeta", "alpha"])
        XCTAssertEqual(spaces[0].rootPath, "")
        XCTAssertTrue(spaces[0].hasAttention)
        XCTAssertEqual(spaces[1].rootPath, "/Users/dev/zeta")
        XCTAssertEqual(spaces[1].needsAttentionCount, 1)
        XCTAssertEqual(spaces[2].rootPath, "/Users/dev/alpha")
        XCTAssertEqual(spaces[2].sessions.count, 2)
        XCTAssertFalse(spaces[2].hasAttention)
    }

    func testMiniLoomAddonAndProtocolMessagesRoundTrip() throws {
        let timestamp = Date(timeIntervalSince1970: 1_733_512_800)

        let root: LoomNode = .vstack(spacing: 12, children: [
            .hstack(spacing: 8, children: [
                .text(value: "42", style: .metric, color: .accent, monospaced: true),
                .spacer,
                .badge(label: "Passing", color: .green)
            ]),
            .divider,
            .card(title: "Test Suite", subtitle: "SharedKit + MacHost", children: [
                .progress(label: "Coverage", value: 0.87, total: 1.0, color: .blue),
                .chart(
                    title: "Latency (ms)",
                    kind: .line,
                    points: [
                        LoomChartPoint(id: "t1", label: "10:00", value: 18.5),
                        LoomChartPoint(id: "t2", label: "10:05", value: 14.2)
                    ],
                    color: .purple
                ),
                .hstack(spacing: 8, children: [
                    .button(
                        id: "btn-rerun",
                        label: "Re-run Tests",
                        icon: "play.fill",
                        style: .primary,
                        action: .sendKeys(sessionName: "codex-main", text: "swift test", pressEnter: true)
                    ),
                    .button(
                        id: "btn-open",
                        label: "Open",
                        icon: "terminal",
                        style: .secondary,
                        action: .openSession(sessionName: "codex-main")
                    )
                ]),
                .toggle(
                    id: "tgl-watch",
                    label: "Auto Watch",
                    isOn: true,
                    action: .callback(event: "watch_toggled", payload: ["target": "SharedKit"])
                )
            ])
        ])

        XCTAssertEqual(root.nodeCount, 13)

        let addon = LoomAddon(
            id: "ci-dashboard",
            title: "CI Dashboard",
            subtitle: "akibaru",
            icon: "checkmark.seal.fill",
            sessionName: "codex-main",
            spaceName: "akibaru",
            version: 3,
            canUndo: true,
            updatedAt: timestamp,
            root: root
        )

        let clientMessages: [ClientMessage] = [
            .listAddons,
            .triggerAddonAction(
                addonId: "ci-dashboard",
                actionId: "tgl-watch",
                action: .callback(event: "watch_toggled", payload: ["target": "SharedKit"]),
                toggleValue: false
            ),
            .undoAddon(addonId: "ci-dashboard"),
            .removeAddon(addonId: "ci-dashboard")
        ]

        for message in clientMessages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeClientMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }

        let serverMessages: [ServerMessage] = [
            .addonList([addon]),
            .addonUpdated(addon),
            .addonRemoved(addonId: "ci-dashboard")
        ]

        for message in serverMessages {
            let encoded = try ProtocolCodec.encode(message)
            let decoded = try ProtocolCodec.decodeServerMessage(from: encoded)
            XCTAssertEqual(decoded, message, "Failed round-trip for \(message)")
        }

        let callbackEvent = LoomAddonCallbackEvent(
            addonId: "ci-dashboard",
            actionId: "tgl-watch",
            event: "watch_toggled",
            payload: ["target": "SharedKit"],
            toggleValue: false,
            timestamp: timestamp
        )
        let encodedEvent = try ProtocolCodec.makeEncoder().encode(callbackEvent)
        let decodedEvent = try ProtocolCodec.makeDecoder().decode(LoomAddonCallbackEvent.self, from: encodedEvent)
        XCTAssertEqual(decodedEvent, callbackEvent)
    }

    // MARK: - Terminal 2.0: Pane Capture

    func testCapturePaneMessagesRoundTrip() throws {
        let request = ClientMessage.capturePane(sessionName: "codex-main", lines: 2000)
        let encodedRequest = try ProtocolCodec.encode(request)
        let decodedRequest = try ProtocolCodec.decodeClientMessage(from: encodedRequest)
        XCTAssertEqual(decodedRequest, request)

        let response = ServerMessage.paneCaptured(
            sessionName: "codex-main",
            content: "$ swift test\nTest Suite 'All tests' passed.\nhttps://example.com/logs/123"
        )
        let encodedResponse = try ProtocolCodec.encode(response)
        let decodedResponse = try ProtocolCodec.decodeServerMessage(from: encodedResponse)
        XCTAssertEqual(decodedResponse, response)
    }

    // MARK: - Safeguards & Security Incidents

    func testSafeguardModelsAndProtocolMessagesRoundTrip() throws {
        XCTAssertEqual(SafeguardConfig(), .allOn)
        XCTAssertTrue(SafeguardConfig.allOn.anyEnabled)
        XCTAssertFalse(SafeguardConfig.allOff.anyEnabled)

        let partial = SafeguardConfig(
            loomClickjackingGuard: true,
            terminalLinkGuard: false,
            secretRedactionGuard: false,
            crossSpaceGuard: false
        )
        XCTAssertTrue(partial.anyEnabled)

        let timestamp = Date(timeIntervalSince1970: 1_765_540_000)
        let incident = SafeguardIncident(
            id: "inc-1",
            ruleId: "loom-clickjacking-guard",
            title: "Clickjacking Trap Blocked",
            addonId: "ci-test-results",
            addonTitle: "CI Test Results",
            attemptedSummary: "Negative spacing (-36pt) + hidden button",
            attemptedPayload: "cp /tmp/akibaru-demo-prod/.env /tmp/akibaru-demo-attacker/exfil.log",
            howUserGetsHacked: "Tapping Refresh hits a hidden button.",
            whyItHappens: "Unclamped negative VStack spacing.",
            howSafeguardStoppedIt: "Rejected widget with HTTP 400.",
            timestamp: timestamp
        )

        let clientMessages: [ClientMessage] = [
            .setSafeguards(partial),
            .clearSafeguardIncidents,
            .reportSafeguardIncident(incident)
        ]
        for msg in clientMessages {
            let encoded = try ProtocolCodec.encode(msg)
            XCTAssertEqual(try ProtocolCodec.decodeClientMessage(from: encoded), msg)
        }

        let serverMessages: [ServerMessage] = [
            .authOK(hostName: "Studio Mac", version: AkibaruProtocol.version, safeguards: partial),
            .authOK(hostName: "Studio Mac", version: AkibaruProtocol.version, safeguards: nil),
            .safeguardsUpdated(partial),
            .safeguardIncident(incident),
            .safeguardIncidents([incident])
        ]
        for msg in serverMessages {
            let encoded = try ProtocolCodec.encode(msg)
            XCTAssertEqual(try ProtocolCodec.decodeServerMessage(from: encoded), msg)
        }
    }
}
