import SwiftUI
import SwiftData

// MARK: - Book Workspace

struct BookWorkspace: View {
    var project: WritingProject
    @State private var selectedModule: BookModule? = .manuscript
    @State private var selectedCharacter: Character? = nil
    @State private var selectedChapter: Chapter? = nil
    @State private var selectedLocation: WorldLocation? = nil
    @State private var locationTabs: [UUID: WorldLocationTab] = [:]
    @State private var selectedTrack: TimelineTrack? = nil
    @State private var textJump: TextJump? = nil

    @AppStorage("showChapterLabels") private var showLabels: Bool = false
    @State private var showFilterPopover = false
    @Environment(\.dismiss) private var dismiss
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    enum BookModule: String, CaseIterable, Identifiable {
        case manuscript    = "Рукопись"
        case characters    = "Персонажи"
        case worldBuilding = "Мироустройство"
        case timeline      = "Таймлайн"
        case similar       = "Похожие места"
        case search        = "Поиск"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .manuscript:    return "doc.text"
            case .characters:    return "person.2"
            case .worldBuilding: return "globe.europe.africa"
            case .timeline:      return "calendar.day.timeline.left"
            case .similar:       return "square.on.square"
            case .search:        return "magnifyingglass"
            }
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            WorkspaceSidebar(
                items: BookModule.allCases,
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
            if selectedModule == .timeline {
                TimelineWorkspaceView(project: project, selectedTrack: $selectedTrack)
                    .navigationTitle("")
            } else if selectedModule == .similar {
                SimilarPlacesView(project: project, onOpen: open)
                    .navigationTitle("")
            } else if selectedModule == .search {
                ProjectSearchView(
                    project: project,
                    scope: .book,
                    onChapterSelect: { chapter, place in
                        textJump = place
                        selectedChapter = chapter
                        selectedModule = .manuscript
                    },
                    onCharacterSelect: { character in
                        selectedCharacter = character
                        selectedModule = .characters
                    }
                )
                .navigationTitle("")
            } else {
                HStack(spacing: 0) {
                    // ── Средняя колонка (список) ─────────────────────────
                    listColumn
                        .frame(width: 220)
                        .background(Color("PrimaryAccent"))

                    // ── Разделитель ──────────────────────────────────────
                    Rectangle()
                        .fill(Color("Border"))
                        .frame(width: 0.5)

                    // ── Detail (редактор / карточка) ─────────────────────
                    detailColumn
                        .frame(maxWidth: .infinity)
                        .background(Color("PrimaryAccent"))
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
            ToolbarItem(placement: .principal) {
                   if selectedModule == .worldBuilding, let location = selectedLocation {
                       ScrollView(.horizontal, showsIndicators: false) {
                           HStack(spacing: 2) {
                               ForEach(WorldLocationTab.allCases) { tab in
                                   let isActive = (locationTabs[location.id] ?? .info) == tab
                                   Text(LocalizedStringKey(tab.rawValue))
                                       .font(.body)
                                       .foregroundStyle(isActive ? Color("AccentColor") : Color("PrimaryText"))
                                       .padding(.horizontal, 15)
                                       .padding(.vertical, 4)
                                       .background(
                                           RoundedRectangle(cornerRadius: 12)
                                               .fill(isActive ? Color("AccentColor").opacity(0.15) : Color.clear)
                                       )
                                       .clipShape(RoundedRectangle(cornerRadius: 12))
                                       .contentShape(RoundedRectangle(cornerRadius: 12))
                                       .onTapGesture {
                                           locationTabs[location.id] = tab
                                       }
                               }
                           }
                           .padding(.horizontal, 10)
                       }
                       .frame(maxWidth: .infinity)
                       .glassCapsule()
                   } else if selectedModule == .manuscript, let chapter = selectedChapter {
                       EditorToolsGroup(exportText: { chapter.text }, exportName: chapter.title)
                   }
               }
            .sharedBackgroundVisibility(.hidden)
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

                       if selectedModule == .manuscript {
                           Group {
                               Button {
                                   showLabels.toggle()
                               } label: {
                                   GlassToolbarIcon("tag", isActive: showLabels, size: 36, glass: false)
                               }
                               .buttonStyle(PressButtonStyle())
                               .help("Цветные метки")

                               Button {
                                   showFilterPopover = true
                               } label: {
                                   GlassToolbarIcon("line.3.horizontal.decrease", isActive: ChapterListFilter.isActive, size: 36, glass: false)
                               }
                               .buttonStyle(PressButtonStyle())
                               .help("Фильтр")
                               .popover(isPresented: $showFilterPopover, arrowEdge: .bottom) {
                                   ChapterFilterPopover()
                               }
                           }
                           .transition(.opacity)
                       }
                   }
                   .animation(.smooth(duration: 0.3), value: selectedModule)
                   .toolbarSlots(4)
               }
               .sharedBackgroundVisibility(.hidden)

               // Заголовок окна скрыт (WindowStyler), и без распорки поиск прижимается влево,
               // когда в центре тулбара ничего нет
               ToolbarSpacer(.flexible, placement: .automatic)
               ToolbarItem(placement: .automatic) {
                   WorkspaceSearchBar(project: project) { result in
                       if let chapter   = result.chapter   { selectedChapter = chapter;    selectedModule = .manuscript }
                       if let character = result.character { selectedCharacter = character; selectedModule = .characters }
                   }
                   .frame(width: 260)
               }
               .sharedBackgroundVisibility(.hidden)
           }
        .onChange(of: selectedModule) { _, newModule in
            if newModule != .characters { selectedCharacter = nil }
            if newModule != .manuscript { /* сохраняем selectedChapter для навигации из поиска */ }
            if newModule != .worldBuilding { selectedLocation = nil }
        }
        .background(WindowStyler(token: "\(String(describing: selectedModule))|\(String(describing: columnVisibility))").frame(width: 0, height: 0))
    }

    @ViewBuilder
    private var listColumn: some View {
        switch selectedModule {
        case .none:
            Color("PrimaryAccent")
        case .characters:
            CharacterListView(project: project, selectedCharacter: $selectedCharacter)
        case .manuscript:
            ChapterListView(project: project, selectedChapter: $selectedChapter)
        case .worldBuilding:
            WorldBuildingLocationListView(project: project, selectedLocation: $selectedLocation)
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
        case .characters:
            if let character = selectedCharacter {
                CharacterCardView(character: character) { chapter in
                    selectedChapter = chapter
                    selectedModule = .manuscript
                }
            } else if (project.characters ?? []).isEmpty {
                Theme.Palette.background
            } else {
                placeholderView(icon: "person", text: "Выберите персонажа")
            }
        case .manuscript:
            if let chapter = selectedChapter {
                ChapterEditorView(chapter: chapter, jump: $textJump, onOpenPassage: open)
            } else if (project.chapters ?? []).isEmpty {
                Theme.Palette.background
            } else {
                placeholderView(icon: "doc.text", text: "Выберите главу")
            }
        case .worldBuilding:
            if let location = selectedLocation {
                WorldBuildingLocationDetailView(
                    location: location,
                    selectedTab: Binding(
                        get: { locationTabs[location.id] ?? .info },
                        set: { locationTabs[location.id] = $0 }
                    )
                )
            } else if (project.worldBuilding?.locations ?? []).isEmpty {
                Theme.Palette.background
            } else {
                placeholderView(icon: "mappin.and.ellipse", text: "Выберите локацию")
            }
        default:
            placeholderView(icon: "doc.text", text: "Выберите главу")
        }
    }

    @ViewBuilder
    private func placeholderView(icon: String, text: LocalizedStringKey) -> some View {
        ZStack {
            Color("PrimaryAccent").ignoresSafeArea()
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

    /// Открывает главу на нужном отрывке.
    private func open(_ passage: BookPassage) {
        guard let chapter = (project.chapters ?? []).first(where: { $0.id == passage.chapterID }) else { return }
        textJump = TextJump(passage)
        selectedChapter = chapter
        selectedModule = .manuscript
    }

    private func handleBack() {
        if selectedModule == .characters, selectedCharacter != nil {
            selectedCharacter = nil
            return
        }
        if selectedModule == .manuscript, selectedChapter != nil {
            selectedChapter = nil
            return
        }
        if selectedModule == .worldBuilding, selectedLocation != nil {
            selectedLocation = nil
            return
        }

        if selectedModule != .manuscript {
            selectedModule = .manuscript
            return
        }

        dismiss()
    }
}

// MARK: - Text Editor View

struct TextEditorView: View {
    @State private var text: String = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text("Начните писать свою историю здесь...")
                    .foregroundStyle(Color("SecondaryText").opacity(0.6))
                    .font(.system(.body, design: .serif))
                    .padding(.top, 20)
                    .padding(.leading, 36)
                    .allowsHitTesting(false)
                    .background(Color("PrimaryAccent"))
            }
            TextEditor(text: $text)
                .font(.system(.body, design: .serif))
                .padding(.horizontal, 30)
                .scrollContentBackground(.hidden)
                .background(Color("PrimaryAccent"))
        }
        .background(Color("PrimaryAccent"))
    }
}

typealias PlatformImage = NSImage
extension Image {
    init(platformImage: NSImage) { self.init(nsImage: platformImage) }
}

// MARK: - Toolbar Button Style

struct AccentToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(configuration.isPressed ? Color("AccentColor").opacity(0.2) : Color.clear)
            )
            .animation(.easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

