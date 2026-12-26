import AuthenticationServices
import RunTrackCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var strava: StravaService
    @EnvironmentObject private var plans: PlanStore
    @EnvironmentObject private var social: SocialService
    @EnvironmentObject private var health: HealthService
    @State private var voiceOptions = CoachVoice.options
    @State private var maxHeartRate = CoachVoice.maxHeartRate ?? 0
    @Environment(\.dismiss) private var dismiss
    @State private var friendName = ""
    @State private var confirmStopSharing = false
    @State private var coachKey = ""
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var connectError: String?
    @State private var isConnecting = false
    @State private var customClientID = ""
    @State private var customClientSecret = ""
    @AppStorage("weeklyGoalKm") private var weeklyGoalKm = 20.0
    @AppStorage("voiceGuidance") private var voiceGuidance = true
    @AppStorage("openRouteServiceKey") private var openRouteServiceKey = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $weeklyGoalKm, in: 5...150, step: 5) {
                        HStack {
                            Label("Weekly goal", systemImage: "target")
                            Spacer()
                            Text("\(Int(weeklyGoalKm)) km")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                } header: {
                    Text("Goal")
                } footer: {
                    plans.plan == nil ? Text("The ring on the home screen fills up as you get closer to this distance each week.") : Text("While you follow a training plan, the ring uses the plan's distance for the week instead.")
                }

                Section {
                    if plans.hasCoachKey {
                        Label(CoachService.usesOwnKey || AppMode.isDemo ? String(localized: "Coach is ready") : String(localized: "Coach is ready (key built into this app)"), systemImage: "sparkles")
                            .foregroundStyle(Theme.climb)
                    }
                    NavigationLink {
                        CoachMemoryView()
                    } label: {
                        Label("What your coach knows", systemImage: "brain.head.profile")
                    }
                    SecureField(plans.hasCoachKey ? String(localized: "Replace API key") : String(localized: "Anthropic API key"), text: $coachKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Save key") {
                        plans.setCoachKey(coachKey)
                        coachKey = ""
                    }
                    .disabled(coachKey.trimmingCharacters(in: .whitespaces).isEmpty)
                    if CoachService.usesOwnKey {
                        Button("Remove key", role: .destructive) { plans.setCoachKey("") }
                    }
                } header: {
                    Text("AI coach")
                } footer: {
                    Text("The coach uses Claude (\(Coach.model)). Create a key at console.anthropic.com; usage is billed to that account, usually a few cents per answer. The key stays in this iPhone's keychain. Your goal, plan, recent run numbers and what you told your coach are sent with each question.")
                }

                Section {
                    if strava.isConnected {
                        Label("Connected to Strava", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("Disconnect", role: .destructive) { strava.disconnect() }
                    } else if strava.isConfigured {
                        Button {
                            Task { await connect() }
                        } label: {
                            if isConnecting {
                                ProgressView()
                            } else {
                                Text("Connect Strava")
                            }
                        }
                        .disabled(isConnecting)
                    } else {
                        Text("This build has no Strava API application. Enter your own below.")
                            .foregroundStyle(.secondary)
                    }
                    if let connectError {
                        Text(connectError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Strava")
                } footer: {
                    Text("Once connected, each run has an Upload to Strava button on its page.")
                }

                Section {
                    TextField("Client ID", text: $customClientID)
                        .keyboardType(.numberPad)
                    SecureField("Client Secret", text: $customClientSecret)
                    Button("Use these") {
                        strava.setCustomCredentials(clientID: customClientID, clientSecret: customClientSecret)
                        customClientSecret = ""
                    }
                    .disabled(customClientID.isEmpty || customClientSecret.isEmpty)
                    if strava.customCredentialsInUse {
                        Button("Go back to the built-in application", role: .destructive) {
                            strava.setCustomCredentials(clientID: "", clientSecret: "")
                            customClientID = ""
                        }
                    }
                } header: {
                    Text("Your own Strava API application")
                } footer: {
                    Text("Only needed if Strava refuses your account. Create an application at strava.com/settings/api with the callback domain localhost, then enter its Client ID and Client Secret here. Changing this disconnects Strava.")
                }

                if social.isSetUp, let me = social.me {
                    Section {
                        HStack {
                            Label("Friend code", systemImage: "person.text.rectangle")
                            Spacer()
                            Text(FriendCode.display(me.code))
                                .font(.body.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        HStack {
                            TextField("Your own name (friends see this)", text: $friendName)
                                .onSubmit { Task { await social.rename(to: friendName) } }
                            if friendName != me.name, !friendName.trimmingCharacters(in: .whitespaces).isEmpty {
                                Button("Save") { Task { await social.rename(to: friendName) } }
                            }
                        }
                        Toggle(isOn: Binding(get: { social.shareMaps }, set: { social.shareMaps = $0 })) {
                            Label("Share maps of my runs", systemImage: "map")
                        }
                        Toggle(isOn: Binding(get: { social.hideMapEnds }, set: { social.hideMapEnds = $0 })) {
                            Label("Hide start and finish", systemImage: "eye.slash")
                        }
                        .disabled(!social.shareMaps)
                        Button("Stop sharing", role: .destructive) { confirmStopSharing = true }
                    } header: {
                        Text("Friends")
                    } footer: {
                        Text("Map changes also update the runs you shared in the last 30 days. Hide start and finish leaves out the first and last 300 m, so the map does not show where you live.")
                    }
                }

                Section {
                    Toggle(isOn: $voiceOptions.steps) {
                        Label("Each step of a session", systemImage: "list.number")
                    }
                    Toggle(isOn: $voiceOptions.pace) {
                        Label("Too fast or too slow", systemImage: "speedometer")
                    }
                    Toggle(isOn: $voiceOptions.heartRate) {
                        Label("Heart rate too high", systemImage: "heart.fill")
                    }
                    Toggle(isOn: $voiceOptions.splits) {
                        Label("Pace after each kilometer", systemImage: "flag.fill")
                    }
                    Toggle(isOn: $voiceOptions.fuel) {
                        Label("When to take a gel or drink", systemImage: "drop.fill")
                    }
                    Stepper(value: $maxHeartRate, in: 0...230, step: 1) {
                        HStack {
                            Label("Max heart rate", systemImage: "waveform.path.ecg")
                            Spacer()
                            Text(maxHeartRate >= 120 ? "\(Int(maxHeartRate)) bpm" : String(localized: "Unknown"))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    if let estimate = HeartRateLimits.estimatedMax(age: health.age, runs: health.runs), Int(estimate) != Int(maxHeartRate) {
                        Button("Use estimate: \(Int(estimate)) bpm") { maxHeartRate = estimate }
                    }
                } header: {
                    HStack {
                        Text("Coach voice during runs")
                        Spacer()
                        InfoButton(topic: .voice)
                    }
                } footer: {
                    Text("Your coach talks to you through your earbuds on the iPhone and the Watch. Heart rate cues keep easy runs below four fifths of your max heart rate; they need the Watch.")
                }
                .onChange(of: voiceOptions) { _, value in
                    CoachVoice.options = value
                    plans.voiceSettingsChanged()
                }
                .onChange(of: maxHeartRate) { _, value in
                    CoachVoice.maxHeartRate = value >= 120 ? value : nil
                    plans.voiceSettingsChanged()
                }

                Section {
                    Toggle(isOn: $voiceGuidance) {
                        Label("Spoken directions", systemImage: "speaker.wave.2.fill")
                    }
                    TextField("openrouteservice key (optional)", text: $openRouteServiceKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())
                } header: {
                    Text("Routes")
                } footer: {
                    Text("Routes are planned with Apple Maps walking paths. With a free openrouteservice key from account.heigit.org they come from OpenStreetMap instead, which knows more park and forest trails.")
                }

                Section {
                    NavigationLink {
                        RunLogsView()
                    } label: {
                        Label("Run logs", systemImage: "doc.text.magnifyingglass")
                    }
                } footer: {
                    Text("A record of each run, to share when something went wrong.")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(verbatim: "RunTrack \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                customClientID = strava.customClientID
                friendName = social.me?.name ?? ""
            }
            .confirmationDialog("Stop sharing with friends?", isPresented: $confirmStopSharing, titleVisibility: .visible) {
                Button("Stop sharing and delete", role: .destructive) {
                    Task { await social.stopSharing() }
                }
            } message: {
                Text("Your runs, profile and shared routes are deleted from iCloud, and nobody can follow you with your code any more. Your runs stay in Apple Health.")
            }
        }
    }

    private func connect() async {
        guard let url = strava.authorizationURL else { return }
        isConnecting = true
        connectError = nil
        defer { isConnecting = false }
        do {
            let callback = try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: StravaAPI.redirectScheme)
            try await strava.completeAuthorization(callback: callback)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // The runner closed the sign-in page: not an error worth showing.
        } catch StravaAPI.CallbackError.denied {
            connectError = String(localized: "Strava access was not approved.")
        } catch StravaAPI.CallbackError.missingWritePermission {
            connectError = String(localized: "RunTrack needs the permission to upload activities. Connect again and leave that box ticked.")
        } catch {
            connectError = error.localizedDescription
        }
    }
}
