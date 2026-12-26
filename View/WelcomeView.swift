import SwiftUI
import SwiftData
import Foundation
import AuthenticationServices
import AppKit

// MARK: - Стартовый экран

struct WelcomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \WritingProject.createdAt, order: .reverse) private var projects: [WritingProject]

    @StateObject private var signInManager = AppleSignInManager.shared
    @State private var isShowingCreateSheet = false
    @State private var isShowingImportSheet = false
    @State private var selectedProject: WritingProject? = nil
    @State private var isShowingSettings = false
    @State private var showSignOutAlert = false
    @State private var showAboutPopover = false

    /// Последние изменённые — первыми.
    private var sortedProjects: [WritingProject] {
        projects.sorted { $0.lastEditedAt > $1.lastEditedAt }
    }

    private let columns = [
        GridItem(.adaptive(minimum: 260, maximum: 360), spacing: Theme.Spacing.l)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    ScrollView {
                        VStack(spacing: 0) {
                            Spacer(minLength: Theme.Spacing.xxl)

                            logo(height: geo.size.height)

                            createButton
                                .padding(.top, Theme.Spacing.l)

                            importButton
                                .padding(.top, Theme.Spacing.xs)

                            if !projects.isEmpty {
                                projectsGrid
                                    .padding(.top, Theme.Spacing.xxl + Theme.Spacing.s)
                            }

                            Spacer(minLength: Theme.Spacing.xxl)
                        }
                        .frame(maxWidth: 1120)
                        .padding(.horizontal, Theme.Spacing.xxl)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height)
                    }
                    .scrollIndicators(.never)
                }

                bottomBar
            }
            .background(Theme.Palette.background.ignoresSafeArea())
            .navigationDestination(item: $selectedProject) { project in
                MainWorkspaceView(project: project)
            }
        }
        .sheet(isPresented: $isShowingCreateSheet) {
            CreateProjectSheet()
        }
        // Книгу могли удалить в настройках или на другом Mac — убираем и её векторы
        .task(id: Set(projects.map(\.id))) {
            await EmbeddingService.shared.projectsChanged(Set(projects.map(\.id)))
        }
        .sheet(isPresented: $isShowingImportSheet) {
            ImportSheet { selectedProject = $0 }
        }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView()
        }
        .focusedSceneValue(\.settingsShown, $isShowingSettings)
        .background(WindowStyler().frame(width: 0, height: 0))
    }

    // MARK: Логотип

    /// Размер логотипа следует за высотой окна: крупно в полноэкранном режиме,
    /// компактно в маленьком окне.
    private func logo(height: CGFloat) -> some View {
        Text("Impulse")
            .font(.system(size: min(max(height * 0.22, 112), 230), weight: .thin, design: .serif))
            .foregroundStyle(Theme.Palette.accent)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Создание

    private var createButton: some View {
        Button {
            isShowingCreateSheet = true
        } label: {
            Label("Создать проект", systemImage: "plus")
                .font(.title3.weight(.medium))
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: 280, height: 52)
                .contentShape(Capsule())
        }
        .buttonStyle(GlassCapsuleButtonStyle(glass: .impulseBackground))
        .keyboardShortcut("n", modifiers: .command)
    }

    /// Второстепенное действие — без стекла, чтобы не спорить с «Создать проект».
    private var importButton: some View {
        Button {
            isShowingImportSheet = true
        } label: {
            Text("Импортировать книгу")
                .font(.body)
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.horizontal, Theme.Spacing.m)
                .frame(height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .keyboardShortcut("i", modifiers: [.command, .shift])
    }

    // MARK: Проекты

    private var projectsGrid: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            Text("Проекты")
                .textCase(.uppercase)
                .font(.caption.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.leading, Theme.Spacing.xxs)

            LazyVGrid(columns: columns, spacing: Theme.Spacing.l) {
                ForEach(sortedProjects) { project in
                    ProjectCard(project: project) {
                        selectedProject = project
                    }
                }
            }
        }
    }

    // MARK: Нижняя панель

    private var bottomBar: some View {
        HStack(spacing: Theme.Spacing.s) {
            account
            Spacer()

            // Обе кнопки — в одной стеклянной капсуле.
            HStack(spacing: 0) {
                barButton("questionmark", help: "Справка") {
                    showAboutPopover = true
                }
                .popover(isPresented: $showAboutPopover, arrowEdge: .top) {
                    AboutPopoverView()
                }

                barButton("gearshape", help: "Настройки") {
                    isShowingSettings = true
                }
            }
            .padding(.horizontal, Theme.Spacing.xxs)
            .glassEffect(.impulseBackground, in: .capsule)
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.l - Theme.Spacing.xxs)
    }

    /// Кнопка внутри общей стеклянной капсулы: своего стекла нет, зона клика 44×44.
    private func barButton(_ icon: String, help: LocalizedStringKey,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .help(help)
    }

    @ViewBuilder
    private var account: some View {
        if signInManager.isSignedIn, let user = signInManager.signedInUser {
            HStack(spacing: Theme.Spacing.s) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.Palette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(user.fullName)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Text("iCloud")
                        .font(.caption)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                Button {
                    showSignOutAlert = true
                } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressButtonStyle())
                .help("Выйти из аккаунта")
                .alert("account.alert.title", isPresented: $showSignOutAlert) {
                    Button("account.alert.signout") {
                        signInManager.signOut()
                    }
                    Button("account.alert.delete", role: .destructive) {
                        Task { await signInManager.deleteAccount() }
                    }
                    Button("account.alert.cancel", role: .cancel) {}
                } message: {
                    Text("account.alert.message")
                }
            }
        } else {
            Button {
                if let window = NSApp.keyWindow {
                    signInManager.signIn(presentingWindow: window)
                }
            } label: {
                Label("Войти через Apple", systemImage: "apple.logo")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Theme.Palette.accent)
                    .padding(.horizontal, Theme.Spacing.l - Theme.Spacing.xxs)
                    .frame(height: 44)
                    .contentShape(Capsule())
            }
            .buttonStyle(GlassCapsuleButtonStyle(glass: .impulseBackground))
        }
    }
}

// MARK: - Карточка проекта
//
// Карточки — это контент, поэтому они без стекла (стекло только для элементов
// управления): спокойная поверхность + тонкая рамка, на наведение рамка золотеет.

private struct ProjectCard: View {
    let project: WritingProject
    let open: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                HStack(alignment: .top) {
                    Image(systemName: project.type.icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.Palette.accent)
                        .frame(width: 42, height: 42)
                        .background(
                            Theme.Palette.accent.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.medium + 2, style: .continuous)
                        )
                    Spacer()
                    Text(project.lastEditedAt, format: .relative(presentation: .named))
                        .font(.callout)
                        .foregroundStyle(Theme.Palette.textSecondary)
                }

                Spacer(minLength: 0)

                Text(project.title.isEmpty ? String(localized: "Без названия") : project.title)
                    .font(.system(.title2, design: .serif, weight: .medium))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: Theme.Spacing.xs - 2) {
                    Text(LocalizedStringKey(project.type.rawValue))
                    if project.type != .visualNovel {
                        Text("·")
                        Text("\(project.totalWordCount) слов")
                    }
                }
                .font(.callout)
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(1)
            }
            .padding(Theme.Spacing.l - Theme.Spacing.xxs)
            .frame(maxWidth: .infinity, minHeight: 184, maxHeight: 184, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.large + 4, style: .continuous)
                    .fill(Theme.Palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.large + 4, style: .continuous)
                    .strokeBorder(
                        isHovered ? Theme.Palette.accent.opacity(0.5) : Theme.Palette.border,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.large + 4, style: .continuous))
        }
        .buttonStyle(PressButtonStyle(scale: 0.98))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
        }
        .contextMenu {
            Button("Открыть", action: open)
        }
    }
}

// MARK: - About Popover

private struct AboutPopoverView: View {
    private let appVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Заголовок
            HStack(spacing: 10) {
                if let appIcon = NSApp.applicationIconImage {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Impulse")
                        .font(.system(.body, design: .serif, weight: .semibold))
                        .foregroundStyle(Color("PrimaryText"))
                    Text("Версия \(appVersion)")
                        .font(.caption)
                        .foregroundStyle(Color("SecondaryText").opacity(0.6))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            // Ссылки
            VStack(spacing: 0) {
                AboutRow(icon: "keyboard", label: "Горячие клавиши") { ShortcutsWindow.show() }
                Divider().padding(.leading, 36)
                AboutLinkRow(icon: "globe", label: "Сайт", url: "https://impulseleap.com")
                Divider().padding(.leading, 36)
                AboutLinkRow(icon: "lock.shield", label: "Политика конфиденциальности", url: "https://impulseleap.com/privacy")
                Divider().padding(.leading, 36)
                AboutLinkRow(icon: "envelope", label: "Поддержка", url: "mailto:hello@impulseleap.com")
                Divider().padding(.leading, 36)
                AboutLinkRow(icon: "book.pages", label: "Справка", url: "https://impulseleap.com/impulse")
            }
            .padding(.vertical, 4)
        }
        .frame(width: 270)
        .background(Color("PrimaryAccent"))
    }
}

private struct AboutLinkRow: View {
    let icon: String
    let label: LocalizedStringKey
    let url: String

    var body: some View {
        AboutRow(icon: icon, label: label, isExternal: true) {
            if let url = URL(string: url) { NSWorkspace.shared.open(url) }
        }
    }
}

private struct AboutRow: View {
    let icon: String
    let label: LocalizedStringKey
    /// Стрелка справа: откроется браузер или почта.
    var isExternal = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Palette.accent.opacity(0.8))
                    .frame(width: 20)
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isExternal {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.Palette.textSecondary.opacity(0.6))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Создание проекта

struct CreateProjectSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var projectTitle = ""
    @State private var selectedType: ProjectType = .book

    let types = ProjectType.allCases

    var body: some View {
        ZStack {
            Color("PrimaryAccent").ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {

                // ── Заголовок ──
                HStack {
                    Text("Новый проект")
                        .font(.system(.title3, design: .serif, weight: .semibold))
                        .foregroundStyle(Color("PrimaryText"))
                    Spacer()
                    Button("Отмена") { dismiss() }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color("SecondaryText"))
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 20)

                Divider()
                    .background(Color("Border"))

                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {

                        // ── Название ──
                        VStack(alignment: .leading, spacing: 8) {
                            Text("НАЗВАНИЕ")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color("SecondaryText"))
                                .tracking(0.8)

                            TextField("Название проекта", text: $projectTitle)
                                .textFieldStyle(.plain)
                                .font(.body)
                                .foregroundStyle(Color("PrimaryText"))
                                .padding(10)
                                .background(Color("AccentColor").opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                        }

                        // ── Тип проекта ──
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ТИП ПРОЕКТА")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color("SecondaryText"))
                                .tracking(0.8)

                            VStack(spacing: 6) {
                                ForEach(types, id: \.self) { type in
                                    Button {
                                        selectedType = type
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: type.icon)
                                                .foregroundStyle(selectedType == type ? Color("AccentColor") : Color("SecondaryText"))
                                                .frame(width: 20)
                                            Text(LocalizedStringKey(type.rawValue))
                                                .foregroundStyle(selectedType == type ? Color("PrimaryText") : Color("SecondaryText"))
                                            Spacer()
                                            if selectedType == type {
                                                Image(systemName: "checkmark")
                                                    .foregroundStyle(Color("AccentColor"))
                                                    .font(.caption.weight(.semibold))
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 9)
                                        .background(
                                            selectedType == type
                                                ? Color("AccentColor").opacity(0.12)
                                                : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(24)
                }

                Divider()
                    .background(Color("Border"))

                // ── Кнопка создать ──
                Button(action: createProject) {
                    Text("Начать работу")
                        .font(.body.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(projectTitle.isEmpty ? Color("AccentColor").opacity(0.3) : Color("AccentColor"), lineWidth: 1))
                        .foregroundStyle(projectTitle.isEmpty ? Color("AccentColor").opacity(0.4) : Color("AccentColor"))
                }
                .buttonStyle(.plain)
                .disabled(projectTitle.isEmpty)
                .padding(24)
            }
        }
        .frame(minWidth: 380, minHeight: 420)
    }

    private func createProject() {
        let newProject = WritingProject(title: projectTitle, type: selectedType)
        modelContext.insert(newProject)
        do {
            try modelContext.save()
            dismiss()
        } catch {
            // Ошибка сохранения — контекст откатится автоматически
        }
    }
}
