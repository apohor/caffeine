import Foundation
import Observation
import SwiftData
import CaffeineKit

/// Asks the hosted coach about a shot and keeps the answer on the shot.
@MainActor
@Observable
final class CoachModel {
    private(set) var quota: CoachAPI.QuotaState?
    private(set) var working: Set<UUID> = []
    var message: String?
    /// Set when the user needs Pro for what they asked; the UI shows the paywall.
    var needsPro = false

    @ObservationIgnored private let store: ProStore
    @ObservationIgnored private let client: CoachClient?

    init(store: ProStore, baseURL: URL? = AppSettings.coachURL) {
        self.store = store
        client = baseURL.map { CoachClient(baseURL: $0) }
    }

    var isAvailable: Bool { client != nil }

    func refreshQuota() async {
        guard let client, let proof = try? await store.proof() else { return }
        quota = try? await client.status(proof: proof)
    }

    func analyze(_ shot: ShotRecord) async {
        guard let client else { message = Self.unavailable; return }
        working.insert(shot.id)
        defer { working.remove(shot.id) }
        do {
            let proof = try await store.proof()
            let (analysis, q) = try await client.analyze(shot.coachShot, proof: proof)
            shot.analysisModel = analysis.model
            shot.analysisScore = analysis.rating?.score
            shot.analysisSummary = analysis.summary
            if let q { quota = q }
        } catch {
            handle(error)
        }
    }

    func coach(_ shot: ShotRecord, siblings: [ShotRecord]) async {
        guard let client else { message = Self.unavailable; return }
        guard store.isPro else { needsPro = true; return }
        working.insert(shot.id)
        defer { working.remove(shot.id) }
        do {
            let proof = try await store.proof()
            let (s, q) = try await client.coach(shot.coachShot, siblings: siblings.map(\.coachSibling), proof: proof)
            shot.suggestionChange = s.change
            shot.suggestionRationale = s.rationale
            if let q { quota = q }
        } catch {
            handle(error)
        }
    }

    private static let unavailable = "The coach isn't set up in this build."

    private func handle(_ error: Error) {
        switch error as? CoachAPI.Failure {
        case let .quota(reason, state)?:
            quota = state ?? quota
            switch reason {
            case "free_used":
                message = "You've used this month's free analyses."
                needsPro = true
            case "pro_daily_cap":
                message = "That's today's limit for the coach. It resets tomorrow."
            default:
                needsPro = true
            }
        case .busy?:
            message = "The coach is busy. Try again in a minute."
        case .unverified?:
            message = "The App Store couldn't confirm this copy of the app."
        case .server?, .badResponse?:
            message = "The coach had a problem. Try again later."
        case nil:
            message = "Couldn't reach the coach. Check your connection."
        }
    }
}
