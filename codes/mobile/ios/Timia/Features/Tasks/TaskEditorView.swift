import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

private struct TaskChoiceOption: Identifiable {
    let id: String
    let label: String
    let color: Color
}

private let taskPriorityOptions = [
    TaskChoiceOption(id: "1", label: "低", color: Color(hex: "#3B82F6")),
    TaskChoiceOption(id: "2", label: "中", color: Color(hex: "#22C55E")),
    TaskChoiceOption(id: "3", label: "高", color: Color(hex: "#EAB308")),
    TaskChoiceOption(id: "4", label: "紧急", color: Color(hex: "#EF4444"))
]

private let taskStatusOptions = [
    TaskChoiceOption(id: "todo", label: "待办", color: TaskStatusPalette.todo),
    TaskChoiceOption(id: "doing", label: "进行中", color: TaskStatusPalette.doing),
    TaskChoiceOption(id: "done", label: "已完成", color: TaskStatusPalette.done),
    TaskChoiceOption(id: "archived", label: "已归档", color: TaskStatusPalette.archived)
]

private enum TaskEditorFocusField: Hashable {
    case title
    case body
    case comment
}

enum TaskEditorChange {
    case saved(
        ItemResponse,
        workspaceId: String,
        projectId: String,
        assigneeUserId: String?,
        participantUserIds: [String],
        createdBy: UserBrief?
    )
    case deleted(String)
}

struct TaskEditorView: View {
    enum Mode: Equatable {
        case create
        case createOn(Date)
        case createAt(Date)
        case createIn(workspaceId: String, projectId: String)
        case naturalLanguage(NaturalLanguageParseResponse, spokenText: String)
        case fromStickyNote(parse: StickyNoteAIParse, workspaceId: String, projectId: String)
        case edit(ScheduleTask)
    }

    let mode: Mode
    let onItemChanged: ((TaskEditorChange) -> Void)?
    let onSaved: () -> Void

    init(
        mode: Mode,
        onItemChanged: ((TaskEditorChange) -> Void)? = nil,
        onSaved: @escaping () -> Void
    ) {
        self.mode = mode
        self.onItemChanged = onItemChanged
        self.onSaved = onSaved
    }

    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @State private var workspaces: [WorkspaceCard] = []
    @State private var projects: [Project] = []
    @State private var memberOptions: [AssignableUser] = []
    @State private var workspaceId = ""
    @State private var projectId = ""
    @State private var assigneeUserId = ""
    @State private var participantUserIds: Set<String> = []
    @State private var title = ""
    @State private var bodyText = ""
    @State private var details = ""
    @State private var place = PlaceValue.empty
    @State private var color = "#FFFFFF"
    @State private var status = "todo"
    @State private var priority = "1"
    @State private var startDate = Date()
    @State private var endDate = Date().addingTimeInterval(3600)
    @State private var completedDate = Date()
    @State private var repeatKind: String = "none"
    @State private var comments: [TaskComment] = []
    @State private var newComment = ""
    @State private var version = 1
    @State private var isSaving = false
    @State private var isDeleting = false
    @State private var isShowingDeleteConfirmation = false
    @State private var isPrepared = false
    /// Once the user edits负责人/成员, async detail/member reloads must not clobber them.
    @State private var peopleTouched = false
    /// Workspace chosen from the voice draft. A later reload must not drop it.
    @State private var parsedWorkspaceId: String?
    /// Project chosen from the voice draft. A later reload must not drop it.
    @State private var lockedParsedProjectId: String?
    @State private var creatorDisplayName = ""
    @State private var createdBy: UserBrief?
    @State private var isCreatingWorkspace = false
    @State private var isCreatingProject = false
    @State private var errorMessage: String?
    @State private var attachments: [FileOut] = []
    @State private var pendingMedia: [PendingTaskMedia] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var attachmentThumbs: [String: Data] = [:]
    @State private var previewImageID: String?
    @FocusState private var focusedField: TaskEditorFocusField?

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var naturalLanguageResponse: NaturalLanguageParseResponse? {
        if case let .naturalLanguage(response, _) = mode { return response }
        return nil
    }

    private var spokenText: String {
        if case let .naturalLanguage(_, spokenText) = mode { return spokenText }
        return ""
    }

    private var stickyNoteParse: StickyNoteAIParse? {
        if case let .fromStickyNote(parse, _, _) = mode { return parse }
        return nil
    }

    var body: some View {
        Form {
            PinnedTagSelect(
                title: "空间",
                selection: $workspaceId,
                items: workspaceTagItems,
                emptyText: "暂无可用工作空间",
                searchPlaceholder: "搜索工作空间",
                onCreate: { isCreatingWorkspace = true }
            )
            .onChange(of: workspaceId) { oldValue, newValue in
                guard oldValue != newValue else { return }
                focusedField = nil
                guard isPrepared else { return }
                let keepParsedSelection = lockedParsedProjectId != nil && newValue == parsedWorkspaceId
                if !keepParsedSelection {
                    lockedParsedProjectId = nil
                    parsedWorkspaceId = nil
                    projectId = ""
                    memberOptions = []
                    resetPeopleSelection()
                }
                Task { await loadProjects() }
            }

            PinnedTagSelect(
                title: "项目",
                selection: $projectId,
                items: projectTagItems,
                emptyText: workspaceId.isEmpty ? "请先选择空间" : "该空间下暂无可选项目",
                searchPlaceholder: "搜索项目",
                onCreate: workspaceId.isEmpty ? nil : { isCreatingProject = true }
            )
            .onChange(of: projectId) { oldValue, newValue in
                guard oldValue != newValue else { return }
                focusedField = nil
                guard isPrepared else { return }
                if lockedParsedProjectId != nil, newValue == lockedParsedProjectId {
                    return
                }
                lockedParsedProjectId = nil
                memberOptions = []
                resetPeopleSelection()
                Task { await loadMemberOptions() }
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("标题")
                    .fixedSize()
                    .frame(width: 40, alignment: .leading)
                TextField("请输入标题", text: $title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focused($focusedField, equals: .title)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .body }
            }

            HStack(alignment: .top, spacing: 10) {
                Text("描述")
                    .fixedSize()
                    .frame(width: 40, alignment: .leading)
                    .padding(.top, 11)
                TextField("请输入描述", text: $bodyText, axis: .vertical)
                    .lineLimit(2...8)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                    .focused($focusedField, equals: .body)
            }

            TaskChoiceRow(
                title: "优先级",
                selection: $priority,
                options: taskPriorityOptions,
                onSelection: { focusedField = nil }
            )
            TaskChoiceRow(
                title: "状态",
                selection: $status,
                options: taskStatusOptions,
                onSelection: { focusedField = nil }
            )

            VStack(alignment: .leading, spacing: 12) {
                DatePicker(
                    "开始时间",
                    selection: $startDate,
                    displayedComponents: [.date, .hourAndMinute]
                )
                DatePicker(
                    "结束时间",
                    selection: $endDate,
                    in: startDate...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                if status == "done" {
                    DatePicker(
                        "完成时间",
                        selection: $completedDate,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }
            }
            .onChange(of: startDate) { oldValue, newValue in
                focusedField = nil
                guard endDate <= newValue else { return }
                let previousDuration = max(3_600, endDate.timeIntervalSince(oldValue))
                endDate = newValue.addingTimeInterval(previousDuration)
            }
            .onChange(of: status) { oldValue, newValue in
                focusedField = nil
                if isPrepared, newValue == "done", oldValue != "done" {
                    completedDate = Date()
                }
            }
            .onChange(of: endDate) { _, _ in focusedField = nil }
            .onChange(of: completedDate) { _, _ in focusedField = nil }

            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    "重复",
                    isOn: Binding(
                        get: { repeatKind != "none" },
                        set: { enabled in
                            focusedField = nil
                            if enabled {
                                if repeatKind == "none" { repeatKind = "daily" }
                            } else {
                                repeatKind = "none"
                            }
                        }
                    )
                )
                if repeatKind != "none" {
                    Picker("频率", selection: $repeatKind) {
                        Text("每天").tag("daily")
                        Text("每周").tag("weekly")
                        Text("每月").tag("monthly")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: repeatKind) { _, _ in focusedField = nil }
                    Text(isEditing
                         ? "将以本任务为模板,创建一组新的重复任务;已有副本不会同步修改。"
                         : "将按所选频率在本周期内创建一组独立任务,各副本之间互不关联。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ColorPicker("任务颜色", selection: Binding(
                get: { Color(hex: color) },
                set: {
                    focusedField = nil
                    color = $0.hexString ?? "#FFFFFF"
                }
            ))

            PlaceSearchField(place: $place) { query in
                let listed: GeoPlaces = try await session.api.request(
                    "/geo/places",
                    query: [
                        URLQueryItem(name: "q", value: query),
                        URLQueryItem(name: "limit", value: "8"),
                    ],
                    response: GeoPlaces.self
                )
                return listed.items
            }

            PhotosPicker(
                selection: $pickerItems,
                maxSelectionCount: FilesAPI.maxItemBindings,
                matching: .any(of: [.images, .videos])
            ) {
                Label("添加图片或视频", systemImage: "photo.badge.plus")
            }
            .disabled(attachments.count + pendingMedia.count >= FilesAPI.maxItemBindings)
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                focusedField = nil
                Task { await consumePicker(items) }
            }

            if !attachments.isEmpty || !pendingMedia.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(attachments) { file in
                            TaskAttachmentThumb(
                                title: file.originalFilename,
                                isVideo: file.kind == "video",
                                data: attachmentThumbs[file.id],
                                onPreview: imagePreviewHandler(kind: file.kind, id: file.id),
                                onDelete: { Task { await deleteAttachment(file) } }
                            )
                        }
                        ForEach(pendingMedia) { media in
                            TaskAttachmentThumb(
                                title: media.filename,
                                isVideo: media.kind == "video",
                                data: media.kind == "image" ? media.data : nil,
                                onPreview: imagePreviewHandler(kind: media.kind, id: pendingPreviewID(media)),
                                onDelete: { pendingMedia.removeAll { $0.id == media.id } }
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            NavigationLink {
                TaskAssigneeSelectionView(
                    users: memberOptions,
                    selection: $assigneeUserId
                )
            } label: {
                LabeledContent("负责人") {
                    Text(assigneeDisplayName)
                        .foregroundStyle(assigneeUserId.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                }
            }
            .disabled(projectId.isEmpty || !isPrepared)

            NavigationLink {
                TaskParticipantsSelectionView(
                    users: memberOptions.filter { $0.userId != assigneeUserId },
                    selection: $participantUserIds
                )
            } label: {
                LabeledContent("成员") {
                    Text(participantDisplayText)
                        .foregroundStyle(participantUserIds.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                }
            }
            .disabled(projectId.isEmpty || !isPrepared)
            .onChange(of: assigneeUserId) { oldValue, newValue in
                if isPrepared, oldValue != newValue {
                    peopleTouched = true
                }
                participantUserIds.remove(newValue)
            }
            .onChange(of: participantUserIds) { oldValue, newValue in
                if isPrepared, oldValue != newValue {
                    peopleTouched = true
                }
            }

            if isEditing {
                LabeledContent("创建人") {
                    Text(creatorDisplayName.isEmpty ? "—" : creatorDisplayName)
                        .foregroundStyle(creatorDisplayName.isEmpty ? .secondary : .primary)
                }
            }

            if let response = naturalLanguageResponse {
                Section("置信度") {
                    LabeledContent("解析置信度") {
                        Text("\(Int((response.confidence * 100).rounded()))%")
                            .fontWeight(.semibold)
                            .foregroundStyle(TimiaTheme.primary)
                    }
                    .accessibilityIdentifier("natural-language-confidence")
                }

                Section("请确认") {
                    let confirmations = naturalLanguageConfirmations(for: response)
                    if confirmations.isEmpty {
                        Label("未发现需要额外确认的内容", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(confirmations.enumerated()), id: \.offset) { _, message in
                            Label(message, systemImage: "exclamationmark.bubble")
                                .font(.subheadline)
                        }
                    }
                }
                .accessibilityIdentifier("natural-language-confirmations")
            }

            // Show AI parse context for sticky note conversion.
            if let parse = stickyNoteParse {
                parseInfoSection(parse)
            }

            if isEditing {
                ForEach(comments) { comment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(comment.authorDisplayName).font(.subheadline.bold()); Spacer(); Text(comment.createdAtLabel).font(.caption).foregroundStyle(.secondary) }
                        Text(comment.body)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("评论")
                            .fixedSize()

                        Button {
                            focusedField = nil
                            Task { await sendComment() }
                        } label: {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 14, weight: .bold))
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(TaskCommentSendButtonStyle(tint: TimiaTheme.primary))
                        .disabled(newComment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("发送评论")
                    }
                    .frame(width: 40, alignment: .leading)

                    TextField("添加评论", text: $newComment, axis: .vertical)
                        .lineLimit(2...4)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
                        .focused($focusedField, equals: .comment)
                }
            }

            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }

            if isEditing {
                Button {
                    focusedField = nil
                    isShowingDeleteConfirmation = true
                } label: {
                    HStack(spacing: 8) {
                        if isDeleting {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "trash.fill")
                        }
                        Text(isDeleting ? "删除中…" : "删除任务")
                            .fontWeight(.bold)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .disabled(isSaving || isDeleting)
                .accessibilityLabel(isDeleting ? "正在删除任务" : "删除任务")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 8, trailing: 0))
            }

            if !spokenText.isEmpty {
                Section("语音识别") {
                    Text(spokenText)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .accessibilityIdentifier("voice-transcript")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") {
                    focusedField = nil
                    dismiss()
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(isSaving ? "保存中…" : "保存") {
                    focusedField = nil
                    Task { await save() }
                }
                    .disabled(
                        isSaving
                            || isDeleting
                            || !isPrepared
                            || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || workspaceId.isEmpty
                            || projectId.isEmpty
                            || endDate <= startDate
                    )
            }
        }
        .overlay {
            if !isPrepared {
                ZStack {
                    Color(.systemBackground).opacity(0.92)
                    ProgressView(isEditing ? "加载任务…" : "加载中…")
                }
                .allowsHitTesting(true)
                .ignoresSafeArea()
            }
        }
        .keyboardDoneToolbar { focusedField = nil }
        .task { await prepare() }
        .onDisappear { focusedField = nil }
        .alert("确认删除任务？", isPresented: $isShowingDeleteConfirmation) {
            Button("取消", role: .cancel) {}
            Button("删除任务", role: .destructive) {
                Task { await deleteTask() }
            }
        } message: {
            Text("删除后无法恢复，请确认是否继续。")
        }
        .sheet(isPresented: $isCreatingWorkspace) {
            NavigationStack {
                WorkspaceFormView(mode: .create) { createdId in
                    Task { await loadWorkspaces(selecting: createdId) }
                }
            }
        }
        .sheet(isPresented: $isCreatingProject) {
            NavigationStack {
                ProjectFormView(workspaceId: workspaceId, mode: .create) { createdId in
                    Task { await loadProjects(selecting: createdId) }
                }
            }
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { previewImageID != nil },
                set: { isPresented in
                    if !isPresented { previewImageID = nil }
                }
            )
        ) {
            TaskImageLightbox(
                images: previewImages,
                startID: previewImageID ?? "",
                files: session.files,
                onClose: { previewImageID = nil }
            )
        }
    }

    private var workspaceTagItems: [PinnedTagItem] {
        workspaces.map {
            PinnedTagItem(id: $0.id, label: $0.name, isFavorite: $0.isFavorite, createdAt: $0.createdAt)
        }
    }

    private var projectTagItems: [PinnedTagItem] {
        projects.map {
            PinnedTagItem(
                id: $0.id,
                label: $0.name,
                hint: $0.description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank,
                isFavorite: $0.isFavorite,
                createdAt: $0.createdAt
            )
        }
    }

    private var assigneeDisplayName: String {
        guard !assigneeUserId.isEmpty else { return "请选择" }
        return memberOptions.first(where: { $0.userId == assigneeUserId })?.displayName
            ?? String(assigneeUserId.prefix(8))
    }

    private var participantDisplayText: String {
        guard !participantUserIds.isEmpty else { return "请选择" }
        let names = memberOptions
            .filter { participantUserIds.contains($0.userId) }
            .map(\.displayName)
        if names.count == participantUserIds.count, names.count <= 2 {
            return names.joined(separator: "、")
        }
        return "已选择 \(participantUserIds.count) 人"
    }

    private func prepare() async {
        isPrepared = false
        defer {
            // Cancelled `.task` restarts still run defer; only mark ready on success.
            if !Task.isCancelled {
                isPrepared = true
            }
        }
        switch mode {
        case .create:
            await loadWorkspaces()
        case let .createOn(date):
            let calendar = Calendar.current
            let day = calendar.startOfDay(for: date)
            startDate = calendar.date(byAdding: .hour, value: 9, to: day) ?? day
            endDate = calendar.date(byAdding: .hour, value: 1, to: startDate)
                ?? startDate.addingTimeInterval(3_600)
            await loadWorkspaces()
        case let .createAt(date):
            startDate = date
            endDate = Calendar.current.date(byAdding: .hour, value: 1, to: date)
                ?? date.addingTimeInterval(3_600)
            await loadWorkspaces()
        case let .createIn(fixedWorkspaceId, fixedProjectId):
            workspaceId = fixedWorkspaceId
            projectId = fixedProjectId
            await loadWorkspaces()
            await loadProjects()
        case let .naturalLanguage(response, spokenText):
            await prepareNaturalLanguage(response, spokenText: spokenText)
        case let .fromStickyNote(parse, wsId, pjId):
            workspaceId = wsId
            projectId = pjId
            if let draft = parse.draft {
                await prepareNaturalLanguage(
                    NaturalLanguageParseResponse(
                        draft: draft,
                        confidence: parse.confidence ?? 0.8,
                        assumptions: parse.assumptions,
                        missingFields: parse.missingFields,
                        ambiguities: parse.ambiguities
                    ),
                    spokenText: ""
                )
            }
            await loadWorkspaces()
            await loadProjects()
        case let .edit(task):
            workspaceId = task.workspaceId
            projectId = task.projectId
            fill(task)
            await loadWorkspaces()
            guard !Task.isCancelled else { return }
            await loadProjects()
            guard !Task.isCancelled else { return }
            await loadDetail(taskId: task.id)
        }
    }

    private func resetPeopleSelection() {
        assigneeUserId = ""
        participantUserIds = []
        peopleTouched = false
    }

    private func fill(_ task: ScheduleTask) {
        title = task.title; bodyText = task.body ?? ""; details = task.details ?? ""
        place = PlaceValue.fromItem(location: task.location, lat: task.locationLat, lng: task.locationLng)
        color = task.color; status = task.status; priority = task.priority ?? "1"; version = task.version
        if !peopleTouched {
            assigneeUserId = task.assignee?.id ?? task.createdBy?.id ?? ""
            participantUserIds = Set((task.participants ?? []).map(\.id))
        }
        mergeMemberBriefs([task.assignee, task.createdBy].compactMap { $0 } + (task.participants ?? []))
        createdBy = task.createdBy
        creatorDisplayName = task.createdBy?.displayName ?? ""
        if let date = Self.parse(task.startAt) { startDate = date }
        if let date = Self.parse(task.endAt) { endDate = date }
        if let date = Self.parse(task.completedAt) { completedDate = date }
        repeatKind = "none"
    }

    private func prepareNaturalLanguage(
        _ response: NaturalLanguageParseResponse,
        spokenText: String
    ) async {
        let draft = response.draft
        title = draft.title
        bodyText = draft.body ?? ""
        place = PlaceValue.fromFreeText(draft.location ?? "")
        status = draft.status
        priority = draft.priority
        if let recurrence = draft.recurrenceText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !recurrence.isEmpty {
            details = "重复：\(recurrence)"
        }

        if let parsedStart = Self.parse(draft.startAt) {
            startDate = parsedStart
        }
        if let parsedEnd = Self.parse(draft.endAt) {
            endDate = parsedEnd
        } else {
            endDate = startDate.addingTimeInterval(3_600)
        }
        if endDate <= startDate {
            endDate = startDate.addingTimeInterval(3_600)
        }

        await loadWorkspaces()

        let workspaceOptions = workspaces.map { NamedOption(id: $0.id, name: $0.name) }
        if let matchedWorkspace = matchNamedOption(
            candidate: draft.workspaceName,
            spokenText: spokenText,
            options: workspaceOptions,
            markers: ["工作空间", "空间"]
        ) {
            parsedWorkspaceId = matchedWorkspace.id
            if workspaceId != matchedWorkspace.id {
                projectId = ""
                memberOptions = []
                if !peopleTouched {
                    resetPeopleSelection()
                }
                workspaceId = matchedWorkspace.id
            }
        }

        await loadProjects()

        let projectOptions = projects
            .filter { !$0.archived }
            .map { NamedOption(id: $0.id, name: $0.name) }
        if let matchedProject = matchNamedOption(
            candidate: draft.projectName,
            spokenText: spokenText,
            options: projectOptions,
            markers: ["项目"]
        ) {
            lockedParsedProjectId = matchedProject.id
            if projectId != matchedProject.id {
                memberOptions = []
                if !peopleTouched {
                    resetPeopleSelection()
                }
                projectId = matchedProject.id
            }
            await loadMemberOptions()
        }

        if !peopleTouched {
            applyNaturalLanguagePeople(draft)
        }
    }

    // MARK: - Sticky note parse info section

    @ViewBuilder
    private func parseInfoSection(_ parse: StickyNoteAIParse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !parse.assumptions.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("模型假设").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(parse.assumptions, id: \.self) { a in
                        Text("· \(a)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            if !parse.missingFields.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("缺失信息").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    ForEach(parse.missingFields, id: \.self) { m in
                        Text("· \(m)").font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
            if !parse.ambiguities.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("歧义").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                    ForEach(parse.ambiguities, id: \.self) { a in
                        Text("· \(a)").font(.caption2).foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TimiaTheme.field, in: RoundedRectangle(cornerRadius: 8))
    }

    private func applyNaturalLanguagePeople(_ draft: NaturalLanguageTaskDraft) {
        if let assigneeName = draft.assigneeName,
           let assignee = memberOptions.first(where: {
               namesMatch($0.displayName, assigneeName) || namesMatch($0.email, assigneeName)
           }) {
            assigneeUserId = assignee.userId
        }

        let participantNames = draft.participantNames
        if !participantNames.isEmpty {
            participantUserIds = Set(memberOptions.compactMap { member in
                participantNames.contains(where: {
                    namesMatch(member.displayName, $0) || namesMatch(member.email, $0)
                }) ? member.userId : nil
            })
            participantUserIds.remove(assigneeUserId)
        }
    }

    private func namesMatch(_ left: String, _ right: String) -> Bool {
        left.trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCaseInsensitiveCompare(
                right.trimmingCharacters(in: .whitespacesAndNewlines)
            ) == .orderedSame
    }

    private func loadWorkspaces(selecting id: String? = nil) async {
        do {
            let cards = sortFavoriteThenCreatedAt(
                try await session.api.request("/workspaces/cards", response: [WorkspaceCard].self)
            )
            guard !Task.isCancelled else { return }
            workspaces = cards
            if let id, workspaces.contains(where: { $0.id == id }) {
                workspaceId = id
            } else if workspaceId.isEmpty, let first = workspaces.first {
                workspaceId = first.id
                await loadProjects()
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadProjects(selecting id: String? = nil) async {
        guard !workspaceId.isEmpty else {
            projects = []
            projectId = ""
            memberOptions = []
            return
        }
        do {
            let loaded = sortFavoriteThenCreatedAt(
                try await session.api.request("/workspaces/\(workspaceId)/projects", response: [Project].self)
            )
            guard !Task.isCancelled else { return }
            projects = loaded
            if let id, projects.contains(where: { $0.id == id }) {
                projectId = id
                if id != lockedParsedProjectId {
                    lockedParsedProjectId = nil
                    parsedWorkspaceId = nil
                }
            } else if let lockedParsedProjectId,
                      projects.contains(where: { $0.id == lockedParsedProjectId }) {
                projectId = lockedParsedProjectId
            } else if !projects.contains(where: { $0.id == projectId }) {
                projectId = projects.first?.id ?? ""
            }
            await loadMemberOptions()
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadMemberOptions() async {
        guard !workspaceId.isEmpty, !projectId.isEmpty else {
            memberOptions = []
            return
        }
        let requestedWorkspaceId = workspaceId
        let requestedProjectId = projectId
        do {
            let context = try await session.api.request(
                "/views/workspace/\(requestedWorkspaceId)/projects/\(requestedProjectId)/task-drawer-context",
                response: TaskDrawerContext.self
            )
            guard !Task.isCancelled else { return }
            guard workspaceId == requestedWorkspaceId, projectId == requestedProjectId else { return }
            let selectedIds = participantUserIds.union([assigneeUserId])
            let selectedFallbacks = memberOptions.filter { selectedIds.contains($0.userId) }
            let currentUser = AssignableUser(
                userId: context.currentUserId,
                email: "",
                displayName: context.currentUserDisplayName
            )
            let contextOptions = mergeMemberOptions(context.memberOptions, preserving: [currentUser])
            memberOptions = mergeMemberOptions(contextOptions, preserving: selectedFallbacks)
            // After the form is ready (or the user already picked people), only refresh
            // options — never prune or auto-fill assignee/participants.
            guard shouldApplyRemoteTaskPeople(peopleTouched: peopleTouched, isPrepared: isPrepared) else {
                return
            }
            if assigneeUserId.isEmpty,
               memberOptions.contains(where: { $0.userId == context.currentUserId }) {
                assigneeUserId = context.currentUserId
            }
            let validIds = Set(memberOptions.map(\.userId))
            participantUserIds = participantUserIds.intersection(validIds)
        } catch {
            guard !Task.isCancelled else { return }
            guard workspaceId == requestedWorkspaceId, projectId == requestedProjectId else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadDetail(taskId: String, commentsOnly: Bool = false) async {
        let sourceWorkspaceId: String
        let sourceProjectId: String
        if case let .edit(task) = mode {
            sourceWorkspaceId = task.workspaceId
            sourceProjectId = task.projectId
        } else {
            sourceWorkspaceId = workspaceId
            sourceProjectId = projectId
        }
        do {
            let detail = try await session.api.request(
                "/views/workspace/\(sourceWorkspaceId)/projects/\(sourceProjectId)/items/\(taskId)/detail",
                response: ItemDetail.self
            )
            guard !Task.isCancelled else { return }
            if commentsOnly {
                comments = detail.comments ?? []
                return
            }
            title = detail.title; bodyText = detail.body ?? ""; details = detail.details ?? ""
            place = PlaceValue.fromItem(location: detail.location, lat: detail.locationLat, lng: detail.locationLng)
            color = detail.color; status = detail.status; priority = detail.priority ?? "1"; version = detail.version; comments = detail.comments ?? []
            if let date = Self.parse(detail.startAt) { startDate = date }
            if let date = Self.parse(detail.endAt) { endDate = date }
            if let date = Self.parse(detail.completedAt) { completedDate = date }
            if !peopleTouched {
                assigneeUserId = detail.assignee?.id ?? detail.createdBy?.id ?? ""
                participantUserIds = Set((detail.participants ?? []).map(\.id))
            }
            mergeMemberBriefs([detail.assignee, detail.createdBy].compactMap { $0 } + (detail.participants ?? []))
            if let creator = detail.createdBy {
                createdBy = creator
            }
            creatorDisplayName = detail.createdBy?.displayName ?? creatorDisplayName
            await loadAttachments(
                workspaceId: sourceWorkspaceId,
                projectId: sourceProjectId,
                itemId: taskId
            )
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        isSaving = true; errorMessage = nil
        do {
            let saved: ItemResponse
            switch mode {
            case .create, .createOn, .createAt, .createIn, .naturalLanguage, .fromStickyNote:
                let created = try await session.api.request(
                    "/workspaces/\(workspaceId)/projects/\(projectId)/items", method: "POST", body: payload(), response: ItemResponse.self
                )
                try await uploadPending(itemId: created.id)
                saved = created
            case let .edit(task):
                let ownershipChanged = workspaceId != task.workspaceId || projectId != task.projectId
                let loc = place.itemLocationPayload
                let update = ItemUpdatePayload(
                    version: version, title: title.trimmingCharacters(in: .whitespacesAndNewlines), body: bodyText.nilIfBlank,
                    color: color.uppercased(), status: status, priority: priority,
                    startAt: Self.format(startDate), endAt: Self.format(endDate),
                    completedAt: status == "done" ? Self.format(completedDate) : nil,
                    details: details.nilIfBlank,
                    assigneeUserId: assigneeUserId.nilIfBlank,
                    participantUserIds: taskParticipantIdsForSave(
                        selected: participantUserIds,
                        assigneeUserId: assigneeUserId
                    ),
                    location: loc.location,
                    locationLat: loc.locationLat,
                    locationLng: loc.locationLng,
                    targetWorkspaceId: ownershipChanged ? workspaceId : nil,
                    targetProjectId: ownershipChanged ? projectId : nil,
                    repeatKind: repeatKind == "none" ? nil : repeatKind
                )
                let updated = try await session.api.request(
                    "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)",
                    method: "PATCH",
                    body: update,
                    response: ItemResponse.self
                )
                try await uploadPending(itemId: task.id)
                saved = updated
            }
            onItemChanged?(
                .saved(
                    saved,
                    workspaceId: workspaceId,
                    projectId: projectId,
                    assigneeUserId: assigneeUserId.nilIfBlank,
                    participantUserIds: taskParticipantIdsForSave(
                        selected: participantUserIds,
                        assigneeUserId: assigneeUserId
                    ),
                    createdBy: createdBy
                )
            )
            onSaved()
            ScreenNotificationManager.shared.scheduleDidChange(api: session.api)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
        isSaving = false
    }

    private var previewImages: [TaskPreviewImage] {
        var images: [TaskPreviewImage] = []
        for file in attachments where file.kind == "image" {
            images.append(
                TaskPreviewImage(
                    id: file.id,
                    title: file.originalFilename,
                    placeholder: attachmentThumbs[file.id],
                    contentPath: file.contentPath
                )
            )
        }
        for media in pendingMedia where media.kind == "image" {
            images.append(
                TaskPreviewImage(
                    id: pendingPreviewID(media),
                    title: media.filename,
                    placeholder: media.data,
                    contentPath: nil
                )
            )
        }
        return images
    }

    private func pendingPreviewID(_ media: PendingTaskMedia) -> String {
        "pending:\(media.id.uuidString)"
    }

    private func imagePreviewHandler(kind: String, id: String) -> (() -> Void)? {
        guard kind == "image" else { return nil }
        return { openImagePreview(id: id) }
    }

    private func openImagePreview(id: String) {
        guard previewImages.contains(where: { $0.id == id }) else { return }
        focusedField = nil
        previewImageID = id
    }

    private func consumePicker(_ items: [PhotosPickerItem]) async {
        let remaining = FilesAPI.maxItemBindings - attachments.count - pendingMedia.count
        guard remaining > 0 else {
            errorMessage = "每个任务最多 20 个附件"
            pickerItems = []
            return
        }
        for item in items.prefix(remaining) {
            let kind = FilesAPI.kind(for: item.supportedContentTypes)
            guard let imported = try? await item.loadTransferable(type: ImportedPickerData.self) else { continue }
            let data = imported.data
            if let message = FilesAPI.validate(data, kind: kind) {
                errorMessage = message
                continue
            }
            let filename = kind == "video" ? "video.mp4" : "image.jpg"
            let mime = kind == "video" ? "video/mp4" : "image/jpeg"
            if isEditing, case let .edit(task) = mode {
                do {
                    let uploaded = try await session.files.upload(
                        data: data,
                        filename: filename,
                        mimeType: mime,
                        kind: kind,
                        workspaceId: workspaceId.isEmpty ? task.workspaceId : workspaceId,
                        projectId: projectId.isEmpty ? task.projectId : projectId,
                        itemId: task.id
                    )
                    attachments.append(uploaded)
                    await cacheThumb(uploaded)
                } catch {
                    errorMessage = error.localizedDescription
                }
            } else {
                pendingMedia.append(PendingTaskMedia(kind: kind, filename: filename, mimeType: mime, data: data))
            }
        }
        pickerItems = []
    }

    private func uploadPending(itemId: String) async throws {
        guard !pendingMedia.isEmpty else { return }
        for media in pendingMedia {
            _ = try await session.files.upload(
                data: media.data,
                filename: media.filename,
                mimeType: media.mimeType,
                kind: media.kind,
                workspaceId: workspaceId,
                projectId: projectId,
                itemId: itemId
            )
        }
        pendingMedia = []
    }

    private func loadAttachments(workspaceId: String, projectId: String, itemId: String) async {
        do {
            attachments = try await session.files.listForItem(
                workspaceId: workspaceId,
                projectId: projectId,
                itemId: itemId
            )
            for file in attachments {
                await cacheThumb(file)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func cacheThumb(_ file: FileOut) async {
        let path = file.kind == "video" ? (file.posterPath ?? file.contentPath) : (file.thumbPath ?? file.contentPath)
        guard let data = try? await session.files.download(path: path) else { return }
        attachmentThumbs[file.id] = data
    }

    private func deleteAttachment(_ file: FileOut) async {
        do {
            try await session.files.delete(id: file.id)
            attachments.removeAll { $0.id == file.id }
            attachmentThumbs[file.id] = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func payload() -> ItemPayload {
        let loc = place.itemLocationPayload
        return ItemPayload(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines), body: bodyText.nilIfBlank, color: color.uppercased(),
            status: status, priority: priority, startAt: Self.format(startDate),
            endAt: Self.format(endDate),
            completedAt: status == "done" ? Self.format(completedDate) : nil,
            details: details.nilIfBlank,
            assigneeUserId: assigneeUserId.nilIfBlank,
            participantUserIds: taskParticipantIdsForSave(
                selected: participantUserIds,
                assigneeUserId: assigneeUserId
            ),
            location: loc.location,
            locationLat: loc.locationLat,
            locationLng: loc.locationLng,
            repeatKind: repeatKind
        )
    }

    private func mergeMemberBriefs(_ briefs: [UserBrief]) {
        let fallbackOptions = briefs.map {
            AssignableUser(userId: $0.id, email: "", displayName: $0.displayName)
        }
        memberOptions = mergeMemberOptions(memberOptions, preserving: fallbackOptions)
    }

    private func mergeMemberOptions(
        _ primary: [AssignableUser],
        preserving fallback: [AssignableUser]
    ) -> [AssignableUser] {
        var byId: [String: AssignableUser] = [:]
        for option in fallback { byId[option.userId] = option }
        for option in primary { byId[option.userId] = option }
        return byId.values.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    private func deleteTask() async {
        guard case let .edit(task) = mode else { return }
        isDeleting = true
        defer { isDeleting = false }
        do {
            _ = try await session.api.request(
                "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)",
                method: "DELETE",
                response: EmptyResponse.self
            )
            onItemChanged?(.deleted(task.id))
            onSaved()
            ScreenNotificationManager.shared.scheduleDidChange(api: session.api)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func sendComment() async {
        guard case let .edit(task) = mode else { return }
        let text = newComment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            _ = try await session.api.request(
                "/workspaces/\(task.workspaceId)/projects/\(task.projectId)/items/\(task.id)/comments", method: "POST",
                body: CommentPayload(body: text, parentCommentId: nil), response: CommentResponse.self
            )
            newComment = ""
            await loadDetail(taskId: task.id, commentsOnly: true)
        } catch { errorMessage = error.localizedDescription }
    }

    private static func parse(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private static func format(_ value: Date) -> String { ISO8601DateFormatter().string(from: value) }

    private var navigationTitle: String {
        if isEditing { return "任务详情" }
        if naturalLanguageResponse != nil || stickyNoteParse != nil { return "确认新任务" }
        return "新建任务"
    }

    private func naturalLanguageConfirmations(for response: NaturalLanguageParseResponse) -> [String] {
        response.assumptions
            + response.ambiguities
            + response.missingFields.map { "请补充或确认：\($0)" }
    }
}

private struct TaskAssigneeSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dismissSearch) private var dismissSearch
    let users: [AssignableUser]
    @Binding var selection: String
    @State private var searchText = ""

    var body: some View {
        List {
            ForEach(filteredUsers) { user in
                Button {
                    selection = user.userId
                    dismiss()
                } label: {
                    TaskMemberOptionRow(user: user, isSelected: selection == user.userId)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == user.userId ? .isSelected : [])
            }
        }
        .navigationTitle("选择负责人")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索姓名或邮箱")
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneToolbar { dismissSearch() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }
            }
        }
        .overlay {
            if filteredUsers.isEmpty, !searchText.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }

    private var filteredUsers: [AssignableUser] {
        filterTaskMembers(users, query: searchText)
    }
}

private struct TaskParticipantsSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dismissSearch) private var dismissSearch
    let users: [AssignableUser]
    @Binding var selection: Set<String>
    /// Draft locally so Form + NavigationLink does not re-render/pop on every toggle.
    @State private var localSelection: Set<String> = []
    @State private var didHydrate = false
    @State private var searchText = ""

    var body: some View {
        List(filteredUsers) { user in
            Button {
                if localSelection.contains(user.userId) {
                    localSelection.remove(user.userId)
                } else {
                    localSelection.insert(user.userId)
                }
            } label: {
                TaskMemberOptionRow(user: user, isSelected: localSelection.contains(user.userId))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(localSelection.contains(user.userId) ? .isSelected : [])
        }
        .navigationTitle("选择成员")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索姓名或邮箱")
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneToolbar { dismissSearch() }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    commitSelection()
                    dismiss()
                }
            }
        }
        .overlay {
            if filteredUsers.isEmpty {
                ContentUnavailableView(
                    searchText.isEmpty ? "暂无可选成员" : "未找到成员",
                    systemImage: searchText.isEmpty ? "person.2.slash" : "magnifyingglass",
                    description: Text(searchText.isEmpty ? "当前项目没有其他可选成员" : "请尝试其他姓名或邮箱")
                )
            }
        }
        .onAppear {
            guard !didHydrate else { return }
            localSelection = selection
            didHydrate = true
        }
        .onDisappear {
            // Swipe-back / system dismiss should still keep the picks.
            guard didHydrate else { return }
            commitSelection()
        }
    }

    private var filteredUsers: [AssignableUser] {
        filterTaskMembers(users, query: searchText)
    }

    private func commitSelection() {
        if selection != localSelection {
            selection = localSelection
        }
    }
}

func taskParticipantIdsForSave(selected: Set<String>, assigneeUserId: String) -> [String] {
    selected.filter { !$0.isEmpty && $0 != assigneeUserId }.sorted()
}

/// Remote member/detail payloads may overwrite people only before the form is ready
/// and before the user has edited负责人/成员.
func shouldApplyRemoteTaskPeople(peopleTouched: Bool, isPrepared: Bool) -> Bool {
    !peopleTouched && !isPrepared
}

private struct TaskMemberOptionRow: View {
    let user: AssignableUser
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(String(user.displayName.prefix(1)).uppercased())
                .font(.subheadline.weight(.bold))
                .foregroundStyle(TimiaTheme.primary)
                .frame(width: 34, height: 34)
                .background(TimiaTheme.primary.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(user.displayName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if !user.email.isEmpty {
                    Text(user.email)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? TimiaTheme.primary : Color.secondary.opacity(0.45))
        }
        .contentShape(Rectangle())
    }
}

private func filterTaskMembers(_ users: [AssignableUser], query: String) -> [AssignableUser] {
    let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return users }
    return users.filter {
        $0.displayName.localizedCaseInsensitiveContains(value)
            || $0.email.localizedCaseInsensitiveContains(value)
    }
}

private struct ImportedPickerData: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { ImportedPickerData(data: $0) }
        DataRepresentation(importedContentType: .movie) { ImportedPickerData(data: $0) }
        DataRepresentation(importedContentType: .mpeg4Movie) { ImportedPickerData(data: $0) }
        DataRepresentation(importedContentType: .quickTimeMovie) { ImportedPickerData(data: $0) }
        DataRepresentation(importedContentType: .data) { ImportedPickerData(data: $0) }
    }
}

private struct PendingTaskMedia: Identifiable {
    let id = UUID()
    let kind: String
    let filename: String
    let mimeType: String
    let data: Data
}

private struct TaskAttachmentThumb: View {
    let title: String
    let isVideo: Bool
    let data: Data?
    var onPreview: (() -> Void)?
    let onDelete: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            previewSurface
            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: -4)
            .zIndex(1)
            .accessibilityLabel("删除 \(title)")
        }
        .accessibilityElement(children: .contain)
    }

    private var thumbnail: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color(.secondarySystemFill)
                    Image(systemName: isVideo ? "video.fill" : "photo")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 72, height: 72)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var previewSurface: some View {
        if let onPreview {
            thumbnail
                .onTapGesture(perform: onPreview)
                .accessibilityElement()
                .accessibilityLabel(previewAccessibilityLabel)
                .accessibilityHint("打开大图")
                .accessibilityAddTraits([.isImage, .isButton])
                .accessibilityAction(.default, onPreview)
                .accessibilityIdentifier("task-attachment-preview")
        } else {
            thumbnail
                .accessibilityElement()
                .accessibilityLabel(previewAccessibilityLabel)
        }
    }

    private var previewAccessibilityLabel: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if isVideo {
            return name.isEmpty ? "视频" : "视频 \(name)"
        }
        if onPreview == nil {
            return name.isEmpty ? "图片" : name
        }
        return name.isEmpty ? "预览图片" : "预览 \(name)"
    }
}

private struct TaskChoiceRow: View {
    let title: String
    @Binding var selection: String
    let options: [TaskChoiceOption]
    let onSelection: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 8) {
                ForEach(options) { option in
                    let isSelected = selection == option.id

                    Button {
                        onSelection()
                        selection = option.id
                    } label: {
                        HStack(spacing: 4) {
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                            }

                            Text(option.label)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                        }
                        .font(.system(size: 13, weight: isSelected ? .bold : .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? Color.white : option.color)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(
                            isSelected ? option.color : option.color.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 9)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(
                                    option.color.opacity(isSelected ? 1 : 0.28),
                                    lineWidth: isSelected ? 2 : 1
                                )
                        }
                        .shadow(
                            color: isSelected ? option.color.opacity(0.24) : .clear,
                            radius: 4,
                            y: 2
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityValue(isSelected ? "已选择" : "")
                }
            }
        }
        .animation(.easeInOut(duration: 0.16), value: selection)
    }
}

private struct TaskCommentSendButtonStyle: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .background(
                tint.opacity(configuration.isPressed ? 0.72 : 1),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.42)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

private extension Color {
    var hexString: String? {
        guard let components = UIColor(self).cgColor.components else { return nil }
        let values = components.count == 2 ? [components[0], components[0], components[0]] : Array(components.prefix(3))
        return String(format: "#%02X%02X%02X", Int(values[0] * 255), Int(values[1] * 255), Int(values[2] * 255))
    }
}


struct NamedOption: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
}

private let placementSuffixes = ["工作空间", "空间", "项目"]
private let placementSeparators = CharacterSet(charactersIn: " \t\n\r_-—·.。,，、/／")
private let leadingParticles: Set<Character> = ["在", "到", "给", "把", "和", "的", "去", "从"]
private let trailingParticles: Set<Character> = ["里", "中", "的", "吧", "啊", "呀", "呢", "吗"]

/// Pick the workspace or project the user named. Spoken text wins over a conflicting model guess.
func matchNamedOption(
    candidate: String?,
    spokenText: String,
    options: [NamedOption],
    markers: [String]
) -> NamedOption? {
    guard !options.isEmpty else { return nil }
    let snapped = snapCandidate(candidate, options: options)
    let spoken = pickFromSpokenText(spokenText, options: options, markers: markers)
    if let spoken, let snapped, normalizeLabel(spoken.name) != normalizeLabel(snapped.name) {
        return spoken
    }
    return spoken ?? snapped
}

func normalizeLabel(_ value: String) -> String {
    var text = compactPlacement(value)
    for suffix in placementSuffixes where text.hasSuffix(suffix) && text.count > suffix.count {
        text.removeLast(suffix.count)
        break
    }
    return text
}

private func pickFromSpokenText(
    _ text: String,
    options: [NamedOption],
    markers: [String]
) -> NamedOption? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let mentions = options.filter { mentioned($0.name, in: trimmed) }
    if let chosen = preferLongest(mentions) {
        return chosen
    }
    let spanHits = hintSpans(in: trimmed, markers: markers).compactMap { snapCandidate($0, options: options) }
    return preferLongest(spanHits)
}

private func snapCandidate(_ candidate: String?, options: [NamedOption]) -> NamedOption? {
    guard let candidate, !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return nil
    }
    let exact = options.filter { normalizeLabel($0.name) == normalizeLabel(candidate) }
    if let chosen = preferLongest(exact) {
        return chosen
    }
    let normCandidate = normalizeLabel(candidate)
    guard normCandidate.count >= 2 else { return nil }
    let contained = options.filter { option in
        let normName = normalizeLabel(option.name)
        guard !normName.isEmpty else { return false }
        if normCandidate.contains(normName) {
            return Double(normName.count) / Double(normCandidate.count) >= 0.67
        }
        if normName.contains(normCandidate) {
            return Double(normCandidate.count) / Double(normName.count) >= 0.67
        }
        return false
    }
    if let chosen = preferLongest(contained) {
        return chosen
    }
    let scored = options.map { option in
        (placementSimilarity(normCandidate, normalizeLabel(option.name)), option)
    }.sorted { $0.0 > $1.0 }
    guard let best = scored.first, best.0 >= 0.72 else { return nil }
    if scored.count > 1, best.0 - scored[1].0 < 0.08,
       normalizeLabel(best.1.name) != normalizeLabel(scored[1].1.name) {
        return nil
    }
    return best.1
}

private func mentioned(_ name: String, in text: String) -> Bool {
    let label = normalizeLabel(name)
    guard label.count >= 2 else { return false }
    let compact = compactPlacement(text)
    if label.allSatisfy(\.isASCII) {
        return asciiBounded(label, in: compact)
    }
    return compact.contains(label)
}

private func asciiBounded(_ label: String, in text: String) -> Bool {
    var search = text.startIndex
    while let range = text.range(of: label, range: search..<text.endIndex) {
        let beforeOk = range.lowerBound == text.startIndex || !isAsciiName(text[text.index(before: range.lowerBound)])
        let afterOk = range.upperBound == text.endIndex || !isAsciiName(text[range.upperBound])
        if beforeOk && afterOk {
            return true
        }
        search = range.upperBound
    }
    return false
}

private func isAsciiName(_ character: Character) -> Bool {
    character.isASCII && (character.isLetter || character.isNumber)
}

private func hintSpans(in text: String, markers: [String]) -> [String] {
    var spans: [String] = []
    for marker in markers.sorted(by: { $0.count > $1.count }) {
        var search = text.startIndex
        while let range = text.range(of: marker, range: search..<text.endIndex) {
            let prefixStart = text.index(range.lowerBound, offsetBy: -16, limitedBy: text.startIndex) ?? text.startIndex
            if let name = trailingName(in: String(text[prefixStart..<range.lowerBound])) {
                spans.append(trimSpan(name))
            }
            let suffixEnd = text.index(range.upperBound, offsetBy: 18, limitedBy: text.endIndex) ?? text.endIndex
            if let name = leadingHintName(in: String(text[range.upperBound..<suffixEnd])) {
                spans.append(trimSpan(name))
            }
            search = range.upperBound
        }
    }
    return spans.filter { !$0.isEmpty }
}

private func trailingName(in prefix: String) -> String? {
    let chars = Array(prefix)
    var end = chars.count
    while end > 0, !isPlacementNameChar(chars[end - 1]) {
        end -= 1
    }
    var start = end
    while start > 0, end - start < 16, isPlacementNameChar(chars[start - 1]) {
        start -= 1
    }
    guard end - start >= 2 else { return nil }
    return String(chars[start..<end])
}

private func leadingHintName(in suffix: String) -> String? {
    var chars = Array(suffix)
    if let first = chars.first, "是叫为：:的".contains(first) {
        chars.removeFirst()
    }
    var count = 0
    while count < chars.count, count < 16, isPlacementNameChar(chars[count]) {
        count += 1
    }
    guard count >= 2 else { return nil }
    return String(chars.prefix(count))
}

private func trimSpan(_ span: String) -> String {
    var chars = Array(span)
    while let first = chars.first, leadingParticles.contains(first) {
        chars.removeFirst()
    }
    while let last = chars.last, trailingParticles.contains(last) {
        chars.removeLast()
    }
    return String(chars)
}

private func isPlacementNameChar(_ character: Character) -> Bool {
    if character.isASCII {
        return character.isLetter || character.isNumber
    }
    guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
        return false
    }
    return (0x4E00...0x9FFF).contains(scalar.value)
}

private func preferLongest(_ options: [NamedOption]) -> NamedOption? {
    var seen = Set<String>()
    var distinct: [NamedOption] = []
    for option in options {
        let key = normalizeLabel(option.name)
        guard !key.isEmpty, seen.insert(key).inserted else { continue }
        distinct.append(option)
    }
    guard !distinct.isEmpty else { return nil }
    let ranked = distinct.sorted { normalizeLabel($0.name).count > normalizeLabel($1.name).count }
    let bestCount = normalizeLabel(ranked[0].name).count
    let top = ranked.filter { normalizeLabel($0.name).count == bestCount }
    return top.count == 1 ? top[0] : nil
}

private func compactPlacement(_ value: String) -> String {
    value
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
        .components(separatedBy: placementSeparators)
        .joined()
}

private func placementSimilarity(_ left: String, _ right: String) -> Double {
    if left == right { return left.isEmpty ? 0 : 1 }
    let distance = levenshtein(Array(left), Array(right))
    let longest = max(left.count, right.count)
    guard longest > 0 else { return 0 }
    return 1 - Double(distance) / Double(longest)
}

private func levenshtein(_ left: [Character], _ right: [Character]) -> Int {
    if left.isEmpty { return right.count }
    if right.isEmpty { return left.count }
    var previous = Array(0...right.count)
    var current = Array(repeating: 0, count: right.count + 1)
    for (i, leftChar) in left.enumerated() {
        current[0] = i + 1
        for (j, rightChar) in right.enumerated() {
            let cost = leftChar == rightChar ? 0 : 1
            current[j + 1] = min(
                current[j] + 1,
                previous[j + 1] + 1,
                previous[j] + cost
            )
        }
        previous = current
    }
    return previous[right.count]
}
