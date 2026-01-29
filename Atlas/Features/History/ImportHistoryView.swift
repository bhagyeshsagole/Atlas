//
//  ImportHistoryView.swift
//  Atlas
//
//  What this file is:
//  - UI for importing workout history from text logs or files.
//  - SERVER-ONLY: All parsing happens on the server. No local fallback.
//
//  Where it's used:
//  - Presented from Settings when user taps "Import Workout History".
//
//  Key concepts:
//  - Paste text or pick .txt file
//  - Server parses workout logs via Edge Function (OpenAI)
//  - NO local parsing, NO fallback — if server fails, show error and stop
//  - Preview with validation before import
//  - Clean, collapsed warnings UI (no spam)
//  - Idempotent import to avoid duplicates
//
//  Safe to change:
//  - UI layout, validation messaging, preview formatting.
//
//  NOT safe to change:
//  - Import logic without updating HistoryImportService.
//  - DO NOT add local parsing fallback.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct ImportHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var historyStore: HistoryStore
    @EnvironmentObject private var syncService: SyncService
    @AppStorage("weightUnit") private var weightUnit: String = "kg"

    @State private var inputText: String = ""
    @State private var isParsing: Bool = false
    @State private var isImporting: Bool = false
    @State private var serverParseResult: ServerParseResult?
    @State private var parseError: ImportParseError?
    @State private var importSummary: ImportPersistResult?
    @State private var showingFilePicker = false
    @State private var showUnparsedLinesExpanded = false
    @State private var parseTask: Task<Void, Never>?

    private var preferredUnit: WorkoutUnits {
        WorkoutUnits(from: weightUnit)
    }

    var body: some View {
        ZStack {
            Color.clear
                .atlasBackground()
                .atlasBackgroundTheme(.workout)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: AppStyle.sectionSpacing) {
                    inputSection
                    parsingIndicator
                    errorSection
                    parseSummarySection
                    previewSection
                    importSummarySection
                }
                .padding(AppStyle.contentPaddingLarge)
            }
        }
        .navigationTitle("Import History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") {
                    parseTask?.cancel()
                    dismiss()
                }
            }
        }
        .fileImporter(
            isPresented: $showingFilePicker,
            allowedContentTypes: [.plainText, .text],
            allowsMultipleSelection: false
        ) { result in
            handleFileImport(result)
        }
        .onDisappear {
            parseTask?.cancel()
        }
    }

    // MARK: - Input Section

    @ViewBuilder
    private var inputSection: some View {
        GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Workout Log")
                    .appFont(.section, weight: .bold)

                Text("Paste your workout history or pick a .txt file. AI will parse your logs into structured workouts.")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)

                TextEditor(text: $inputText)
                    .frame(minHeight: 120)
                    .padding(12)
                    .background(Color.white.opacity(0.08))
                    .cornerRadius(12)
                    .scrollContentBackground(.hidden)
                    .appFont(.caption)
                    .onChange(of: inputText) { _, _ in
                        // Clear previous results when input changes
                        if serverParseResult != nil || parseError != nil {
                            serverParseResult = nil
                            parseError = nil
                        }
                    }

                HStack(spacing: 12) {
                    Button {
                        showingFilePicker = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text")
                            Text("Pick File")
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                        .atlasGlassCard()
                    }
                    .buttonStyle(.plain)
                    .disabled(isParsing || isImporting)

                    Button {
                        startParsing()
                    } label: {
                        HStack(spacing: 8) {
                            if isParsing {
                                ProgressView()
                                    .tint(.primary)
                            } else {
                                Image(systemName: "wand.and.stars")
                                Text("Preview Import")
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                        .atlasGlassCard()
                    }
                    .buttonStyle(.plain)
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isParsing || isImporting)
                }
            }
        }
    }

    // MARK: - Parsing Indicator

    @ViewBuilder
    private var parsingIndicator: some View {
        if isParsing {
            GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                HStack(spacing: 12) {
                    ProgressView()
                        .tint(.primary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Parsing on server...")
                            .appFont(.body, weight: .semibold)
                        Text("AI is extracting exercises and sets")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel") {
                        parseTask?.cancel()
                        isParsing = false
                    }
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Error Section (Server-only: no fallback)

    @ViewBuilder
    private var errorSection: some View {
        if let error = parseError, !isParsing {
            GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange.opacity(0.9))
                        Text("Unable to Parse")
                            .appFont(.body, weight: .bold)
                    }

                    Text(error.errorDescription ?? "An error occurred.")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)

                    // Only show retry for retryable errors
                    if error.isRetryable {
                        Button {
                            startParsing()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.clockwise")
                                Text("Try Again")
                            }
                            .appFont(.caption, weight: .semibold)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .atlasGlassCard()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Parse Summary Section (Ready to Import)

    @ViewBuilder
    private var parseSummarySection: some View {
        if let result = serverParseResult, importSummary == nil, !isParsing {
            let plan = result.plan
            GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                VStack(alignment: .leading, spacing: 12) {
                    // Header
                    HStack {
                        Image(systemName: "tray.full")
                            .foregroundStyle(.blue.opacity(0.8))
                        Text("Ready to Import")
                            .appFont(.body, weight: .bold)
                        Spacer()
                    }

                    // Stats summary line
                    Text("\(plan.days.count) day\(plan.days.count == 1 ? "" : "s") • \(plan.totalExercises) exercise\(plan.totalExercises == 1 ? "" : "s") • \(plan.totalSets) set\(plan.totalSets == 1 ? "" : "s")")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)

                    // Confidence indicator (subtle)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(confidenceColor(plan.meta.confidence))
                            .frame(width: 8, height: 8)
                        Text("Confidence: \(Int(plan.meta.confidence * 100))%")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }

                    // Unparsed lines (collapsed by default) — from SERVER only
                    if !plan.unparsedLines.isEmpty {
                        unparsedLinesSection(plan.unparsedLines)
                    }
                }
            }
        }
    }

    // MARK: - Unparsed Lines (from server only)

    @ViewBuilder
    private func unparsedLinesSection(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showUnparsedLinesExpanded.toggle()
                }
            } label: {
                HStack {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("Unparsed lines: \(lines.count)")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: showUnparsedLinesExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                        .appFont(.caption)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .background(Color.white.opacity(0.05))
                .cornerRadius(8)
            }
            .buttonStyle(.plain)

            if showUnparsedLinesExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.prefix(20).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .appFont(.caption, weight: .regular)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    if lines.count > 20 {
                        Text("+ \(lines.count - 20) more")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }

                    // Copy button
                    Button {
                        UIPasteboard.general.string = lines.joined(separator: "\n")
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.on.doc")
                            Text("Copy All")
                        }
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: - Preview Section

    @ViewBuilder
    private var previewSection: some View {
        if let result = serverParseResult, importSummary == nil, !isParsing {
            let sessions = result.plan.toImportedSessions(preferredUnit: preferredUnit)
            if !sessions.isEmpty {
                GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Preview")
                                .appFont(.section, weight: .bold)
                            Spacer()
                            Text("\(sessions.count) session\(sessions.count == 1 ? "" : "s")")
                                .appFont(.caption, weight: .semibold)
                                .foregroundStyle(.secondary)
                        }

                        ForEach(sessions) { session in
                            sessionPreview(session)
                            if session != sessions.last {
                                Divider()
                                    .background(Color.white.opacity(0.1))
                            }
                        }

                        Button {
                            Task { await importSessions() }
                        } label: {
                            HStack(spacing: 8) {
                                if isImporting {
                                    ProgressView()
                                        .tint(.primary)
                                } else {
                                    Image(systemName: "square.and.arrow.down")
                                    Text("Import")
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .atlasGlassCard()
                        }
                        .buttonStyle(.plain)
                        .disabled(isImporting || sessions.filter({ $0.isValid }).isEmpty)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func sessionPreview(_ session: ImportedSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.routineTitle)
                        .appFont(.body, weight: .bold)
                    Text(formatDate(session.date))
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: session.isValid ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(session.isValid ? .green.opacity(0.8) : .red.opacity(0.8))
            }

            ForEach(session.exercises.prefix(3)) { exercise in
                HStack(spacing: 4) {
                    Text("•")
                        .foregroundStyle(.secondary)
                    Text(exercise.name)
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                    Text("(\(exercise.sets.count) set\(exercise.sets.count == 1 ? "" : "s"))")
                        .appFont(.caption, weight: .regular)
                        .foregroundStyle(.secondary.opacity(0.7))
                }
            }

            if session.exercises.count > 3 {
                Text("+ \(session.exercises.count - 3) more exercise\(session.exercises.count - 3 == 1 ? "" : "s")")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
            }
        }
    }

    // MARK: - Import Summary Section

    @ViewBuilder
    private var importSummarySection: some View {
        if let summary = importSummary {
            GlassCard(cornerRadius: AppStyle.glassCardCornerRadiusLarge, shadowRadius: AppStyle.glassShadowRadiusPrimary) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green.opacity(0.9))
                        Text("Import Complete")
                            .appFont(.body, weight: .bold)
                        Spacer()
                    }
                    Text("Sessions: \(summary.imported) imported\(summary.skipped > 0 ? ", \(summary.skipped) skipped" : "")")
                        .appFont(.caption, weight: .semibold)
                    Text("Exercises: \(summary.totalExercises)  •  Sets: \(summary.totalSets)")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)

                    if !summary.warnings.isEmpty {
                        importWarningsSection(summary.warnings)
                    }

                    // Done button
                    Button {
                        dismiss()
                    } label: {
                        Text("Done")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .atlasGlassCard()
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 8)
                }
            }
        }
    }

    @ViewBuilder
    private func importWarningsSection(_ warnings: [ImportWarning]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text("\(warnings.count) note\(warnings.count == 1 ? "" : "s")")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            ForEach(warnings.prefix(5)) { warning in
                Text("• \(warning.message)")
                    .appFont(.caption, weight: .regular)
                    .foregroundStyle(.secondary)
            }
            if warnings.count > 5 {
                Text("+ \(warnings.count - 5) more")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Actions

    private func startParsing() {
        parseTask?.cancel()
        parseTask = Task {
            await parseLog()
        }
    }

    private func parseLog() async {
        isParsing = true
        parseError = nil
        serverParseResult = nil
        importSummary = nil

        do {
            // SERVER-ONLY: No local parsing, no fallback
            let result = try await ImportParseService.parse(
                text: inputText,
                preferredUnit: preferredUnit,
                timezone: .current,
                defaultDate: Date()
            )
            serverParseResult = result

            #if DEBUG
            print("[IMPORT][UI] Server parse complete: \(result.plan.days.count) days, confidence=\(result.confidence)")
            #endif
        } catch let error as ImportParseError {
            parseError = error
            #if DEBUG
            print("[IMPORT][UI] Server parse error: \(error)")
            #endif
        } catch is CancellationError {
            // User cancelled, do nothing
            #if DEBUG
            print("[IMPORT][UI] Parse cancelled by user")
            #endif
        } catch {
            // Map unknown errors to server error
            parseError = .serverError(error.localizedDescription)
            #if DEBUG
            print("[IMPORT][UI] Unexpected error: \(error)")
            #endif
        }

        isParsing = false
    }

    private func importSessions() async {
        guard let serverParseResult else {
            parseError = .invalidResponse
            return
        }
        isImporting = true
        parseError = nil
        importSummary = nil

        // Convert server plan to ImportedSessions (ONLY from server data)
        let sessions = serverParseResult.plan.toImportedSessions(preferredUnit: preferredUnit)

        // Build import result with unparsed lines from SERVER
        let importResult = ImportResult(
            sessions: sessions,
            warnings: serverParseResult.plan.unparsedLines.map { ImportWarning(message: "Skipped line", line: $0) },
            usedFallbackDate: false
        )

        let result = HistoryImportService.importSessions(importResult, to: modelContext)
        importSummary = result

        if result.imported > 0 {
            // Explicit save to ensure @Query picks up changes immediately
            do {
                try modelContext.save()
            } catch {
                #if DEBUG
                print("[IMPORT] Additional context save failed: \(error)")
                #endif
            }

            // Notify stats stores that data changed so they refresh
            historyStore.notifyDataChanged()

            // Enqueue imported sessions to sync to Supabase
            for session in result.sessions {
                syncService.enqueueSession(session)
            }

            // Process outbox to push to server (sync kick)
            Task.detached { [syncService] in
                await syncService.processOutboxAndPull()
            }

            #if DEBUG
            print("[IMPORT] Enqueued \(result.sessions.count) sessions to sync")
            for session in result.sessions {
                let setCount = session.exercises.reduce(0) { $0 + $1.sets.count }
                print("[IMPORT][SYNC] session=\(session.id) exercises=\(session.exercises.count) sets=\(setCount)")
            }
            #endif

            // Clear input after successful import
            inputText = ""
            self.serverParseResult = nil
        }

        isImporting = false
    }

    private func handleFileImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                // Ensure we have permission to access the file
                guard url.startAccessingSecurityScopedResource() else {
                    parseError = .serverError("Unable to access file.")
                    return
                }
                defer { url.stopAccessingSecurityScopedResource() }

                let content = try String(contentsOf: url, encoding: .utf8)
                inputText = content
                parseError = nil
            } catch {
                parseError = .serverError("Failed to read file: \(error.localizedDescription)")
            }
        case .failure(let error):
            parseError = .serverError("File picker error: \(error.localizedDescription)")
        }
    }

    // MARK: - Helpers

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func confidenceColor(_ confidence: Double) -> Color {
        if confidence >= 0.8 {
            return .green.opacity(0.8)
        } else if confidence >= 0.6 {
            return .yellow.opacity(0.8)
        } else {
            return .orange.opacity(0.8)
        }
    }
}

#Preview {
    NavigationStack {
        ImportHistoryView()
            .modelContainer(for: [WorkoutSession.self], inMemory: true)
    }
}
