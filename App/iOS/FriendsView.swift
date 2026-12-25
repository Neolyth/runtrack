import Charts
import CoreImage.CIFilterBuiltins
import MapKit
import RunTrackCore
import SwiftUI
import UIKit

struct FriendLink: Hashable {
    let code: String
}

/// The Friends tab: the people you follow, their runs, this week's ranking, and your code.
struct FriendsView: View {
    @EnvironmentObject private var social: SocialService
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var plans: PlanStore
    @State private var path = NavigationPath()
    @State private var showInvite = false
    @State private var showRename = false
    @State private var newName = ""

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if !SocialService.isAvailable {
                    ContentUnavailableView(
                        "Friends are not on in this build",
                        systemImage: "person.2.slash",
                        description: Text("Following needs iCloud, which is not set up for this build of RunTrack yet.")
                    )
                } else if social.isSetUp {
                    feed
                } else {
                    SocialIntroView()
                }
            }
            .background(Theme.background)
            .navigationDestination(for: FriendLink.self) { link in
                FriendDetailView(code: link.code)
            }
            .navigationDestination(for: SharedRun.self) { run in
                FriendRunView(run: run)
            }
            .sheet(isPresented: $showInvite) {
                InviteSheet()
            }
            .onAppear {
                if AppMode.isDemo, AppMode.screen == "friend", path.isEmpty {
                    path.append(FriendLink(code: DemoSocial.maxCode))
                }
                if AppMode.isDemo, AppMode.screen == "friends-invite" {
                    // A sheet shown before the screen has appeared does not open.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showInvite = true }
                }
            }
        }
    }

    private var feed: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Friends")
                        .font(.largeTitle.bold())
                    Spacer()
                    if social.isWorking {
                        ProgressView()
                    }
                    Button {
                        showInvite = true
                    } label: {
                        Image(systemName: "person.badge.plus")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                            .background(Theme.cardBackground, in: Circle())
                    }
                    .accessibilityLabel("Add friends")
                }
                .padding(.top, 12)

                if let me = social.me {
                    // Your own name, as your friends see it. Friends' names are the ones they chose.
                    Button {
                        newName = me.name
                        showRename = true
                    } label: {
                        HStack(spacing: 10) {
                            Avatar(profile: me, size: 30)
                            Text("Friends see you as **\(me.name)**")
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("Change")
                                .font(.subheadline)
                        }
                    }
                    .buttonStyle(.plain)
                    .card(padding: 10)
                }

                if let error = social.lastError {
                    Label(error, systemImage: "exclamationmark.icloud")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .card()
                }

                if social.friends.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Follow someone", systemImage: "person.2.fill")
                            .font(.headline)
                            .foregroundStyle(Theme.teal)
                        Text("Send your friend code to the people you run with, and ask for theirs. Once you follow each other you see each other's runs here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Add friends") { showInvite = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .card()
                } else {
                    friendStrip
                    StandingsCard()
                }

                if !social.feed.isEmpty {
                    SectionTitle(text: String(localized: "Latest runs"))
                    ForEach(social.feed) { run in
                        NavigationLink(value: run) {
                            FeedRunCard(run: run)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let mine = social.myRuns.first(where: { !(social.kudos[$0.id] ?? []).isEmpty }) {
                    SectionTitle(text: String(localized: "Kudos for you"))
                    NavigationLink(value: mine) {
                        FeedRunCard(run: mine)
                    }
                    .buttonStyle(.plain)
                }

                if !social.followers.isEmpty {
                    Text("Following you: \(social.followers.map(\.name).formatted(.list(type: .and)))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("Your name", isPresented: $showRename) {
            TextField("Your first name", text: $newName)
            Button("Save") { Task { await social.rename(to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This is the name your friends see for you. Each friend picks their own name.")
        }
        .refreshable {
            await health.reloadRuns()
            await social.sync(runs: health.runs, goal: plans.plan?.goal.title, health: health, force: true)
        }
    }

    private var friendStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(social.friends) { friend in
                    NavigationLink(value: FriendLink(code: friend.code)) {
                        VStack(spacing: 6) {
                            Avatar(profile: friend, size: 58)
                            Text(friend.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                        }
                        .frame(width: 70)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// First visit: pick the name others see, then start sharing.
struct SocialIntroView: View {
    @EnvironmentObject private var social: SocialService
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var plans: PlanStore
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.gradient)
                    Text("Run together")
                        .font(.largeTitle.bold())
                    Text("Follow the people you run with: see their runs and weekly progress, cheer them on with kudos and share routes.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 24)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Your own first name")
                        .font(.subheadline.weight(.semibold))
                    Text("Friends see you under this name. They each pick their own name, so you don't name them.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextField("Your first name", text: $name)
                        .textContentType(.givenName)
                        .focused($nameFocused)
                        .padding(12)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Button {
                        nameFocused = false
                        Task { await social.start(name: name, runs: health.runs, goal: plans.plan?.goal.title, health: health) }
                    } label: {
                        Group {
                            if social.isWorking {
                                ProgressView().tint(.white)
                            } else {
                                Text("Start sharing").font(.title3.weight(.bold))
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || social.isWorking)
                    if let error = social.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(Theme.heart)
                    }
                }
                .card()

                VStack(alignment: .leading, spacing: 8) {
                    Label("What friends see", systemImage: "eye")
                        .font(.headline)
                    Text("Your runs of the last 30 days and every new run: distance, time, pace, heart rate and the map. Also your weekly distance and your training goal. You get a friend code; only people who have it can follow you. You can turn off maps or stop sharing at any time in Settings.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Uses your iCloud account. No new account or password.")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                .card()
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Your code to give out, and a field to follow someone by theirs.
struct InviteSheet: View {
    @EnvironmentObject private var social: SocialService
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var followed: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let me = social.me {
                        VStack(spacing: 12) {
                            Text("Your friend code")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(FriendCode.display(me.code))
                                .font(.system(size: 38, weight: .bold, design: .monospaced))
                                .textSelection(.enabled)
                            if let qr = QRCode.image(for: FriendCode.inviteURL(for: me.code).absoluteString) {
                                Image(uiImage: qr)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 170, height: 170)
                                    .padding(10)
                                    .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            Text("Let a friend scan this with their iPhone camera, or send the code.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            ShareLink(item: inviteMessage(code: me.code, name: me.name)) {
                                Label("Send my code", systemImage: "square.and.arrow.up")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .card()
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Follow someone", systemImage: "person.badge.plus")
                            .font(.headline)
                        Text("Enter their friend code, or paste the message they sent you.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack {
                            TextField("ABCD-EFGH", text: $typed)
                                .font(.system(.title3, design: .monospaced))
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .padding(12)
                                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            PasteButton(payloadType: String.self) { strings in
                                if let text = strings.first, let code = FriendCode.parse(text) {
                                    typed = FriendCode.display(code)
                                }
                            }
                            .labelStyle(.iconOnly)
                            .buttonBorderShape(.roundedRectangle)
                        }
                        Button {
                            guard let code = FriendCode.parse(typed) else { return }
                            Task {
                                if await social.follow(code: code) {
                                    followed = social.profile(for: code)?.name ?? FriendCode.display(code)
                                    typed = ""
                                }
                            }
                        } label: {
                            Text("Follow")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.teal)
                        .disabled(FriendCode.parse(typed) == nil || social.isWorking)
                        if let followed {
                            Label("You now follow \(followed).", systemImage: "checkmark.circle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Theme.teal)
                        } else if let error = social.lastError {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(Theme.heart)
                        }
                    }
                    .card()
                }
                .padding()
            }
            .background(Theme.background)
            .navigationTitle("Add friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func inviteMessage(code: String, name: String) -> String {
        String(localized: "Follow my runs on RunTrack! In the Friends tab, tap + and enter my code \(FriendCode.display(code)). Or open \(FriendCode.inviteURL(for: code).absoluteString)")
    }
}

/// This week's kilometers for you and the people you follow.
struct StandingsCard: View {
    @EnvironmentObject private var social: SocialService
    @EnvironmentObject private var health: HealthService

    var body: some View {
        if let me = social.me {
            let rows = SocialStats.standings(me: (me.code, me.name), myRuns: health.runs, friends: social.friends, friendRuns: social.feed, now: Date())
            let most = max(rows.map(\.distanceMeters).max() ?? 0, 1)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("This week", systemImage: "trophy.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.flame)
                    Spacer()
                    Text("km")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(index == 0 && row.distanceMeters > 0 ? Theme.flame : .secondary)
                            .frame(width: 18)
                        Text(row.isMe ? String(localized: "You") : row.name)
                            .font(.subheadline.weight(row.isMe ? .bold : .regular))
                            .frame(width: 70, alignment: .leading)
                            .lineLimit(1)
                        GeometryReader { geo in
                            Capsule()
                                .fill(row.isMe ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.blue.opacity(0.35)))
                                .frame(width: max(6, geo.size.width * row.distanceMeters / most))
                        }
                        .frame(height: 10)
                        Text(RunFormat.kilometersShort(row.distanceMeters))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
            .card()
        }
    }
}

/// One run in the feed: who, when, numbers, map outline, kudos.
struct FeedRunCard: View {
    @EnvironmentObject private var social: SocialService
    let run: SharedRun

    var body: some View {
        let owner = social.profile(for: run.ownerCode)
        let given = social.kudos[run.id] ?? []
        let isMine = run.ownerCode == social.me?.code
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Avatar(profile: owner, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(isMine ? String(localized: "You") : owner?.name ?? FriendCode.display(run.ownerCode))
                        .font(.headline)
                    Text("\(RunFormat.title(for: run.startDate)) · \(run.startDate.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(alignment: .top, spacing: 8) {
                Metric(value: RunFormat.kilometers(run.distanceMeters), label: "km")
                Metric(value: RunFormat.duration(run.duration), label: String(localized: "time"))
                Metric(value: RunFormat.pace(run.pace), label: "min/km")
                if let heartRate = run.averageHeartRate {
                    Metric(value: String(Int(heartRate.rounded())), label: "bpm")
                }
            }
            if run.track.count > 1 {
                TrackShape(points: run.track)
                    .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .padding(14)
                    .frame(height: 130)
                    .frame(maxWidth: .infinity)
                    .background(Theme.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            HStack(spacing: 8) {
                if isMine {
                    Image(systemName: "hand.thumbsup.fill")
                        .foregroundStyle(Theme.flame)
                } else {
                    Button {
                        Task { await social.toggleKudos(run) }
                    } label: {
                        Image(systemName: social.hasGivenKudos(run) ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.title3)
                            .foregroundStyle(social.hasGivenKudos(run) ? Theme.flame : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Kudos")
                }
                if !given.isEmpty {
                    Text(given.map { $0.giver == social.me?.code ? String(localized: "You") : $0.giverName }.formatted(.list(type: .and)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if !isMine {
                    Text("Give kudos")
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }
        }
        .card()
    }
}

/// A friend's page: weekly distance, goal, their routes and runs.
struct FriendDetailView: View {
    @EnvironmentObject private var social: SocialService
    @EnvironmentObject private var routes: RouteStore
    @Environment(\.dismiss) private var dismiss
    let code: String
    @State private var confirmUnfollow = false
    @State private var savedRouteIDs: Set<UUID> = []

    var body: some View {
        ScrollView {
            if let friend = social.profile(for: code) {
                let weeks = friend.weeks(endingAt: Date())
                let runs = social.feed.filter { $0.ownerCode == code }
                let sharedRoutes = social.friendRoutes.filter { $0.ownerCode == code }
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Avatar(profile: friend, size: 72)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(friend.name)
                                .font(.title.bold())
                            if let goal = friend.goal, !goal.isEmpty {
                                Label(goal, systemImage: "flag.checkered")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.flame)
                            }
                            Text("Updated \(friend.updatedAt.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 8)

                    HStack(spacing: 12) {
                        StatTile(icon: "ruler", tint: Theme.blue, title: String(localized: "This week"), value: RunFormat.kilometersShort(weeks.last?.distanceMeters ?? 0), unit: "km")
                        StatTile(icon: "flame.fill", tint: Theme.flame, title: String(localized: "Streak"), value: "\(friend.streakWeeks)", unit: String(localized: "weeks"))
                    }

                    SectionTitle(text: String(localized: "Weekly distance"), detail: String(localized: "12 weeks"))
                    Chart(weeks) { week in
                        BarMark(
                            x: .value("Week", week.weekStart, unit: .weekOfYear),
                            y: .value("Kilometers", week.distanceMeters / 1000),
                            width: .ratio(0.7)
                        )
                        .foregroundStyle(Theme.gradient)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    .chartYAxisLabel("km")
                    .frame(height: 180)
                    .card()

                    if !sharedRoutes.isEmpty {
                        SectionTitle(text: String(localized: "Shared routes"), detail: "\(sharedRoutes.count)")
                        ForEach(sharedRoutes) { item in
                            FriendRouteRow(route: item.route, saved: savedRouteIDs.contains(item.id)) {
                                routes.save(social.copy(of: item))
                                savedRouteIDs.insert(item.id)
                            }
                        }
                        Text("Saved routes appear in your Routes tab and on your Watch.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    SectionTitle(text: String(localized: "Runs"), detail: String(localized: "last 30 days"))
                    if runs.isEmpty {
                        Text("No runs shared in the last 30 days.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .card()
                    } else {
                        ForEach(runs) { run in
                            NavigationLink(value: run) {
                                FeedRunCard(run: run)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if social.isFollowing(code) {
                        Button("Unfollow \(friend.name)", role: .destructive) { confirmUnfollow = true }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            } else {
                ContentUnavailableView("Not found", systemImage: "person.fill.questionmark")
            }
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Stop following?", isPresented: $confirmUnfollow) {
            Button("Unfollow", role: .destructive) {
                Task {
                    await social.unfollow(code: code)
                    dismiss()
                }
            }
        } message: {
            Text("You will no longer see their runs. They can still see yours if they follow you.")
        }
    }
}

/// A route a friend shared, with a button to save it to your own routes.
struct FriendRouteRow: View {
    let route: Route
    let saved: Bool
    let save: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            RouteShape(route: route)
                .stroke(Theme.gradient, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .padding(8)
                .frame(width: 64, height: 64)
                .background(Theme.teal.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(route.name)
                    .font(.headline)
                    .lineLimit(1)
                Text("\(RunFormat.kilometers(route.distanceMeters)) km · \(Int(route.ascentMeters)) m up")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: save) {
                Label(saved ? String(localized: "Saved") : String(localized: "Save"), systemImage: saved ? "checkmark" : "bookmark")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(saved ? Theme.teal : Theme.blue)
            .disabled(saved)
        }
        .card(padding: 12)
    }
}

/// A friend's run with its map.
struct FriendRunView: View {
    @EnvironmentObject private var social: SocialService
    let run: SharedRun

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if run.track.count > 1 {
                    Map(initialPosition: .automatic) {
                        MapPolyline(coordinates: run.track.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })
                            .stroke(Theme.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    .frame(height: 300)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                FeedRunCard(run: run)
                LazyVGrid(columns: columns, spacing: 12) {
                    StatTile(icon: "ruler", tint: Theme.blue, title: String(localized: "Distance"), value: RunFormat.kilometers(run.distanceMeters), unit: "km")
                    StatTile(icon: "stopwatch", tint: Theme.climb, title: String(localized: "Time"), value: RunFormat.duration(run.duration))
                    StatTile(icon: "speedometer", tint: Theme.energy, title: String(localized: "Average pace"), value: RunFormat.pace(run.pace), unit: "/km")
                    if let heartRate = run.averageHeartRate {
                        StatTile(icon: "heart.fill", tint: Theme.heart, title: String(localized: "Heart rate"), value: "\(Int(heartRate.rounded()))", unit: "bpm")
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .navigationTitle(run.startDate.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A round picture with the runner's initial.
struct Avatar: View {
    let profile: FriendProfile?
    var size: CGFloat = 44

    private var colors: [Color] {
        let palettes: [[Color]] = [[Theme.teal, Theme.blue], [Theme.flame, Theme.heart], [Theme.climb, Theme.blue], [Theme.energy, Theme.flame]]
        let seed = (profile?.code ?? "").unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palettes[seed % palettes.count]
    }

    var body: some View {
        Text(profile?.initial ?? "?")
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
    }
}

/// The outline of a track, scaled to fit.
struct TrackShape: Shape {
    let points: [GeoPoint]

    func path(in rect: CGRect) -> Path {
        guard points.count > 1 else { return Path() }
        let latitudes = points.map(\.latitude), longitudes = points.map(\.longitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(), let minLon = longitudes.min(), let maxLon = longitudes.max() else { return Path() }
        let squash = cos((minLat + maxLat) / 2 * .pi / 180)
        let width = max((maxLon - minLon) * squash, 1e-9), height = max(maxLat - minLat, 1e-9)
        let scale = min(rect.width / width, rect.height / height)
        let dx = (rect.width - width * scale) / 2, dy = (rect.height - height * scale) / 2
        var path = Path()
        for (i, p) in points.enumerated() {
            let point = CGPoint(x: rect.minX + dx + (p.longitude - minLon) * squash * scale,
                                y: rect.minY + dy + (maxLat - p.latitude) * scale)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

enum QRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
