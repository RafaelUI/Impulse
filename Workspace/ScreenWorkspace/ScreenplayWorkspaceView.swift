import SwiftUI
import SwiftData

// MARK: - Screenplay Workspace

struct ScreenplayWorkspace: View {
    var project: WritingProject
    @State private var selectedModule: ScreenModule? = .screenplay
    @State private var selectedRole: ScreenRole? = nil
    @State private var selectedScene: ScreenScene? = nil
    @State private var selectedEvent: UUID? = nil
    @State private var search = ProjectSearch()

    @State private var showSceneInfo = false
    @Environment(\.dismiss) private var dismiss
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    enum ScreenModule: String, CaseIterable, Identifiable {
        case screenplay  = "Сценарий"
        case roles       = "Роли"
        case timeline    = "Таймлайн"
        case comparison  = "Сравнение"
        case search      = "Поиск"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .screenplay:  return "film"
            case .roles:       return "person.2"
            case .timeline:    return "calendar.day.timeline.left"
            case .comparison:  return "rectangle.split.2x1"
            case .search:      return "magnifyingglass"
            }
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebar(
                items: ScreenModule.allCases,
                selection: $selectedModule,
                title: { LocalizedStringKey($0.rawValue) },
                icon: { $0.icon },
                project: project
            )
            .navigationTitle(project.title)
            .toolbar(removing: .sidebarToggle)
            .toolbarDivider()
        } detail: {
            Group {
            if selectedModule == .comparison {
                SceneComparisonView(
                    project: project,
                    openedScene: selectedScene,
                    leadingDivider: columnVisibility != .detailOnly,
                    onOpenScene: { scene in
                        selectedScene = scene
                        selectedModule = .screenplay
                    }
                )
                    .navigationTitle("")
            } else if selectedModule == .timeline {
                TimelineWorkspaceView(
                    project: project,
                    selection: $selectedEvent,
                    leadingDivider: columnVisibility != .detailOnly,
                    links: TimelineLinks(
                        openColumn: { id in
                            selectedScene = (project.scenes ?? []).first { $0.id == id }
                            selectedModule = .screenplay
                        },
                        openRole: { role in
                            selectedRole = role
                            selectedModule = .roles
                        }
                    )
                )
                .navigationTitle("")
            } else if selectedModule == .search {
                ProjectSearchView(
                    project: project,
                    scope: .screenplay,
                    search: search,
                    leadingDivider: columnVisibility != .detailOnly,
                    onOpen: open
                )
                .navigationTitle("")
            } else {
                HStack(spacing: 0) {
                    // ── Средняя колонка (список) ─────────────────────────
                    listColumn
                        .listPanel(backdrop: detailBackground,
                                   leadingDivider: columnVisibility != .detailOnly)

                    // ── Detail ─────────────────────────────────────────
                    detailColumn
                        .frame(maxWidth: .infinity)
                        .background(detailBackground)
                }
                .navigationTitle("")
            }
            }
            .toolbarDivider()
        }
        .navigationBarBackButtonHidden(true)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbarBackground(Color("PrimaryAccent"), for: .windowToolbar)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                GlassToolbarGroup {
                    // Своя прозрачная кнопка вместо системной серой
                    Button {
                        withAnimation(.spring(duration: 0.35, bounce: 0.1)) {
                            columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
                        }
                    } label: {
                        GlassToolbarIcon("sidebar.left", size: 36, glass: false)
                    }
                    .buttonStyle(PressButtonStyle())
                    .help("Боковая панель")
                    Button {
                        handleBack()
                    } label: {
                        GlassToolbarIcon("chevron.left", size: 36, glass: false)
                    }
                    .buttonStyle(PressButtonStyle())
                    .help("Назад")
                }
            }
            .sharedBackgroundVisibility(.hidden)

            ToolbarItem(placement: .principal) {
                if selectedModule == .screenplay, let scene = selectedScene {
                    EditorToolsGroup(exportText: { scene.activeText }, exportName: scene.title)
                }
            }
            .sharedBackgroundVisibility(.hidden)

            // Заголовок окна скрыт (WindowStyler), и без распорки поиск прижимается влево,
            // когда в центре тулбара ничего нет
            ToolbarSpacer(.flexible, placement: .automatic)
            ToolbarItem(placement: .automatic) {
                // В разделе «Поиск» своё поле, второе только путает
                if selectedModule != .search {
                    WorkspaceSearchBar(project: project, scope: .screenplay, onDeepSearch: { text in
                        search.query = text
                        selectedModule = .search
                    }, onSelect: open)
                        .frame(width: 260)
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        // Привязываем события к сценам до того, как их успеют переставить
        .onAppear { TimelineEdit.normalize(project, columns: TimelineWorkspaceView.columnItems(of: project)) }
        .onChange(of: selectedModule) { _, newModule in
            if newModule != .roles      { selectedRole = nil }
            if newModule != .screenplay { /* сохраняем selectedScene для навигации */ }
        }
        .background(WindowStyler(token: "\(String(describing: selectedModule))|\(String(describing: columnVisibility))").frame(width: 0, height: 0))
        .sheet(isPresented: $showSceneInfo) {
            if let scene = selectedScene {
                SceneInfoView(scene: scene, project: project)
                    .frame(minWidth: 640, idealWidth: 720, minHeight: 460)
            }
        }
        .background {
            if selectedScene != nil && selectedModule == .screenplay {
                Button("") { showSceneInfo = true }
                    .keyboardShortcut("i", modifiers: .command)
                    .hidden()
            }
        }
    }

    /// Фон справа от списка: он же виден за скруглёнными углами панели.
    private var detailBackground: Color {
        selectedModule == .screenplay ? Theme.Palette.editor : Theme.Palette.background
    }

    @ViewBuilder
    private var listColumn: some View {
        switch selectedModule {
        case .none:
            Color("PrimaryAccent")
        case .screenplay:
            SceneListView(project: project, selectedScene: $selectedScene)
        case .roles:
            RoleListView(project: project, selectedRole: $selectedRole)
        default:
            ZStack {
                Color("PrimaryAccent").ignoresSafeArea()
                VStack(spacing: 8) {
                    Image(systemName: "hammer")
                        .font(.system(size: 36))
                        .foregroundStyle(Color("SecondaryText").opacity(0.4))
                    Text("В разработке")
                        .foregroundStyle(Color("SecondaryText"))
                }
            }
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        switch selectedModule {
        case .screenplay:
            if let scene = selectedScene {
                SceneEditorView(scene: scene)
            } else if (project.scenes ?? []).isEmpty {
                Theme.Palette.editor
            } else {
                placeholderView(icon: "film", text: "Выберите сцену", background: Theme.Palette.editor)
            }
        case .roles:
            if let role = selectedRole {
                RoleCardView(
                    role: role,
                    onSceneTap: { scene in
                        selectedScene = scene
                        selectedModule = .screenplay
                    },
                    onOpenEvent: { id in
                        selectedEvent = id
                        selectedModule = .timeline
                    },
                    onDelete: { selectedRole = nil }
                )
                .id(role.persistentModelID)
            } else {
                placeholderView(icon: "person", text: "Выберите роль")
            }
        default:
            placeholderView(icon: "film", text: "Выберите сцену")
        }
    }

    @ViewBuilder
    private func placeholderView(icon: String, text: LocalizedStringKey,
                                 background: Color = Theme.Palette.background) -> some View {
        ZStack {
            background.ignoresSafeArea()
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 36))
                    .foregroundStyle(Color("SecondaryText").opacity(0.4))
                Text(text)
                    .font(.body)
                    .foregroundStyle(Color("SecondaryText"))
            }
        }
    }

    /// Открывает найденное поиском.
    private func open(_ result: SearchResult) {
        if let scene = result.scene {
            selectedScene = scene
            selectedModule = .screenplay
        } else if let role = result.screenRole {
            selectedRole = role
            selectedModule = .roles
        } else if let id = result.eventID {
            selectedEvent = id
            selectedModule = .timeline
        }
    }

    private func handleBack() {
        if selectedModule == .roles, selectedRole != nil {
            selectedRole = nil
            return
        }
        if selectedModule == .timeline, selectedEvent != nil {
            selectedEvent = nil
            return
        }
        if selectedModule == .screenplay, selectedScene != nil {
            selectedScene = nil
            return
        }

        if selectedModule != .screenplay {
            selectedModule = .screenplay
            return
        }

        dismiss()
    }
}
