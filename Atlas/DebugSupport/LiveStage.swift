#if DEBUG
import Auth
import SwiftUI

/// Opens one page of a signed-in account on the local demo server: `ATLAS_STAGE=history ATLAS_SCENE=live`. `ATLAS_STAGE=app` opens the whole app.
/// `ATLAS_OPEN` is a link the app follows, such as `atlas://recovery`.
struct LiveStage: View {
    let page: String
    @State private var shell: AppShell?
    @Environment(AuthViewModel.self) private var auth
    @Environment(AthleteSession.self) private var session

    var body: some View {
        Group {
            if page == "app" {
                RootView()
            } else if let shell, let stores = session.stores {
                NavigationStack { content(shell, stores) }.environment(shell)
            } else {
                AtlasRoom()
            }
        }
        .task {
            if Stage.colors != nil || Stage.background != nil { Look.shared.wear(Stage.colors ?? .oceanCoral, on: Stage.background) }
            // The saved session of an earlier start needs a moment.
            try? await Task.sleep(for: .milliseconds(300))
            if case .authenticated = auth.authState {} else { await auth.signInWithEmail(email: "demo@atlas.invalid", password: "654321") }
            guard case .authenticated(let user) = auth.authState else { return }
            IntroHistory().finish(user.id)
            auth.onboardingComplete = true
            let shell = AppShell(account: user.id)
            self.shell = shell
            // The demo server has no Claude, so planned sessions and answers come from the sample assistant.
            for _ in 0..<20 where session.stores == nil { try? await Task.sleep(for: .milliseconds(100)) }
            session.stores?.ask.usePreviewAssistant()
            // The whole app follows the account, so the account gets the background.
            if let background = Stage.background { session.stores?.preferences.change { $0.background = background } }
            if page != "app" { await shell.run() } else if let url = URL(string: Stage.open), url.scheme != nil {
                try? await Task.sleep(for: .seconds(1))
                _ = AppDeepLinkRouter.shared.route(url)
            }
        }
    }

    @ViewBuilder private func content(_ shell: AppShell, _ stores: AthleteStores) -> some View {
        let me = shell.account
        switch page {
        case "history": LogView()
        case "nutrition": NutritionView()
        case "friends": SocialsView()
        case "stats": StatsView(vm: shell.progress).task { await shell.need(.stats) }
        case "lifting": LiftingDetailScreen(vm: shell.progress, userId: me).task { await shell.need(.stats) }
        case "running": RunningDetailScreen(vm: shell.progress, userId: me).task { await shell.need(.stats) }
        case "nutritiondetail": NutritionDetailScreen(userId: me, vm: shell.progress)
        case "recoverydetail": RecoveryDetailScreen(vm: shell.progress, userId: me)
        case "runtypes": RunProgressTrackingScreen(vm: shell.progress, userId: me).task { await shell.need(.stats) }
        case "askabout": DetailAnalyzeSheet(vm: shell.progress, userId: me, topic: .recovery)
        case "rungoal": RunGoalEditSheet(vm: shell.progress, userId: me, goalType: .pace)
        case "streak": StreakDetailScreen(vm: shell.progress).task { await shell.need(.stats) }
        case "rungoals": RunGoalsHubSheet(vm: shell.progress, userId: me).task { await shell.need(.stats) }
        case "groups": HomeTemplateGroupPickerSheet(userId: me, selectedGroupIds: .constant([]))
        case "notes": WorkoutTextParseView(hkWorkout: WorkoutFeedItem(id: UUID(), workoutType: "lift", workoutSubtype: nil, title: "Strength training", startedAt: .now.addingTimeInterval(-7_200), endedAt: .now.addingTimeInterval(-3_600), durationSeconds: 3_600, caloriesBurned: 320, source: .healthKit, runStats: nil, liftStats: nil, notes: nil, appleHealthId: nil), userId: me, existingContext: nil) {}
        case "health": HealthDashboardSheet(metrics: AtlasPreviewData.health, extended: AtlasPreviewData.extendedHealth)
        case "metric": MetricPage(metric: .init(link: Stage.open) ?? .hrv, currentValue: "68 ms", extended: AtlasPreviewData.extendedHealth)
        case "week": HomeView(vm: shell.home, account: me)
        case "profile": ProfileForm(userId: me)
        case "aboutyou": AboutYouPage(stores: stores)
        case "assistants": AssistantsPage(stores: stores)
        case "addassistant": AddAssistant(assistants: stores.assistants)
        case "foodsettings": FoodSettings(account: me)
        case "trainingsettings": TrainingSettings(account: me)
        case "devices": DeviceSettings(account: me)
        case "alerts": NotificationSettings(account: me)
        case "privacy": PrivacySettings(account: me)
        case "about": AboutPage()
        case "settings": ProfileSettingsView(userId: me)
        case "picker": WorkoutPickerSheet(userId: me)
        case "templates": TemplatesView(userId: me)
        case "createtemplate": CreateTemplateView(userId: me) { _ in }
        case "exercises": ExerciseLibraryView(userId: me)
        case "meal": MealLogSheet(userId: me) {}
        case "foodtoday": TodayNutritionDetailSheet(userId: me, onLogMeal: {})
        case "foodday": DayNutritionSheet(date: Calendar.current.date(byAdding: .day, value: -2, to: .now) ?? .now, userId: me, goals: nil)
        case "foodmonth": MonthlyNutritionView(userId: me)
        case "foodhistory": NutritionHistoryView(userId: me, goals: nil)
        case "messages": MessagesView()
        case "search": FriendSearchView()
        case "export": DataExportView(userId: me)
        case "feedback": FeedbackFormView(userId: me)
        case "muscles2": MuscleGroupListView(vm: shell.progress, userId: me).task { await shell.need(.stats) }
        case "exercisedetail":
            ZStack {
                AtlasRoom()
                if let group = shell.progress.muscleGroups().first, let item = shell.progress.exercises(forMuscleGroup: group.name).first { ExerciseDetailView(vm: shell.progress, item: item, userId: me) }
            }
            .task { await shell.need(.stats) }
        case "template": FirstTemplate(account: me)
        case "pickexercise": ExercisePicker(userId: me) { _ in }
        case "pickmany": ExercisePicker(userId: me, added: [ExerciseName.key("Bench Press")]) { _ in }
        case "stretchstart": StretchQuickStartSheet(userId: me) { _ in }
        case "after": AfterWorkoutSheet(store: stores.sessions, session: AfterSession(workout: UUID(), title: "Push day", effort: Stage.open.isEmpty ? nil : 7, feel: Stage.open == "sore" ? .normal : nil)).background { AtlasRoom() }
        case "milestone": MilestoneCelebrationOverlay(milestone: Milestone.catalog[min(Int(Stage.open) ?? 3, Milestone.catalog.count - 1)], onDismiss: {}, duration: 60)
        case "climbsession", "climbsummary": DemoClimb(page: page, account: me)
        case "session", "addset", "summary", "stretch", "exerciselist": DemoSession(page: page, account: me)
        default: Text("No live page \(page)")
        }
    }
}

private struct FirstTemplate: View {
    let account: UUID
    @State private var id: UUID?
    var body: some View {
        ZStack { AtlasRoom(); if let id { TemplateDetailView(templateId: id, userId: account) } }
            .task {
                await ExerciseService.shared.loadTemplates(userId: account)
                id = ExerciseService.shared.templates.first?.id
            }
    }
}

private struct DemoClimb: View {
    let page: String
    let account: UUID
    @State private var logger = ClimbingLoggerService(startedAt: .now.addingTimeInterval(-3_100))
    var body: some View {
        Group { if page == "climbsummary" { BouldingSummaryView(logger: logger, fields: [:]) {} } else { ActiveBouldingView(logger: logger, userId: account) {} } }
            .task {
                logger.startTimer(at: .now.addingTimeInterval(-3_100))
                for (grade, tries, result) in [("V2", 1, ClimbResult.flash), ("V3", 1, .send), ("V4", 3, .send), ("V5", 5, .project), ("V4", 2, .send)] { logger.logClimb(grade: grade, color: tries == 3 ? "Blue" : nil, attempts: tries, result: result) }
            }
    }
}

/// A running workout with a few sets, for a look at the pages during training.
private struct DemoSession: View {
    let page: String
    let account: UUID
    @State private var logger: WorkoutLoggerService?

    var body: some View {
        ZStack {
            AtlasRoom()
            if let logger {
                switch page {
                case "summary": WorkoutSummaryView(logger: logger, userId: account, shouldCelebrate: false) {}
                case "stretch": ActiveStretchingView(logger: logger, userId: account) {}
                case "addset": AddSetSheet(loggedEx: logger.exercises[0], userId: account, logger: logger)
                default: ActiveWorkoutView(logger: logger, userId: account) {}
                }
            }
        }
        .task {
            let service = ExerciseService.shared
            await service.loadExercises(userId: account)
            let isStretch = page == "stretch"
            let picked = service.exercises.prefix(4)
            let made = WorkoutLoggerService(name: isStretch ? "Hips and hamstrings" : "Push day", workoutType: isStretch ? "stretch" : "lift")
            made.startTimer(at: .now.addingTimeInterval(-1_460))
            made.exercises = picked.enumerated().map { index, exercise in
                let sets = isStretch ? (1...3).map { _ in LoggedSet(id: UUID(), weightText: "", repsText: "30", isWarmup: false, isEachHand: false) } : index > 1 ? [] : [(45, 10, true), (135, 8, false), (135, 7, false)].map { LoggedSet(id: UUID(), weightText: "\($0.0)", repsText: "\($0.1)", isWarmup: $0.2, isEachHand: false) }
                return LoggedExercise(exercise: exercise, prefillSets: sets)
            }
            if isStretch, let first = made.exercises.first?.sets.first { made.toggleHold(for: first, now: .now.addingTimeInterval(-9)) }
            if Stage.open == "rest" { made.startRest(seconds: 120) }
            logger = made
        }
    }
}
#endif
