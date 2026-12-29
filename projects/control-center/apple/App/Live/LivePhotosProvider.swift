import Foundation
import Observation
import PanelKit

struct LivePhoto: Identifiable, Hashable, Sendable {
    let id: String
    let collection: String
    let path: String
    let capturedAt: Double
    let groupID: String?
    let filter: String?
}

@MainActor @Observable final class LivePhotosProvider {
    private(set) var photos: [PhotoItem] = []
    private(set) var frames: [LivePhoto] = []
    private(set) var availability: LiveAvailability = .loading
    private(set) var unlocked = false
    private(set) var boothOpen = false
    private(set) var error: String?
    private(set) var pending = false
    @ObservationIgnored private let api: PhotosAPI
    @ObservationIgnored private let cache: PhotoCache
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var contentRevision = 0

    init(api: PhotosAPI, cache: PhotoCache) {
        self.api = api
        self.cache = cache
    }

    func unlock(pin: String) async -> Bool {
        error = nil
        let revision = generation
        do {
            let accepted = try await api.unlock(pin: pin)
            try Task.checkCancellation()
            guard revision == generation else { return false }
            unlocked = accepted
            return accepted
        } catch is CancellationError { return false } catch {
            guard revision == generation else { return false }
            self.error = "Couldn’t connect. Try again."
            return false
        }
    }

    func lock() {
        generation += 1
        if unlocked { unlocked = false }
        if error != nil { error = nil }
    }

    func openBooth() { boothOpen = true }
    func closeBooth() {
        generation += 1
        boothOpen = false
    }

    private func canAccess(_ photo: LivePhoto) -> Bool {
        unlocked || (boothOpen && photo.collection == "booth-photos")
    }

    func refresh() async {
        guard !refreshing else {
            refreshAgain = true
            return
        }
        refreshing = true
        repeat {
            refreshAgain = false
            await load()
        } while refreshAgain && !Task.isCancelled
        refreshing = false
    }

    private func load() async {
        let revision = contentRevision
        do {
            let b = try await api.booth()
            try Task.checkCancellation()
            guard revision == contentRevision else {
                refreshAgain = true
                return
            }
            var seen = Set<String>()
            let loaded = b.groups.flatMap { group in
                group.frames.map { frame in
                    LivePhoto(
                        id: "booth:" + frame.id, collection: "booth-photos", path: frame.path,
                        capturedAt: frame.capturedAt, groupID: group.groupId, filter: group.filter)
                }
            }.filter { seen.insert($0.id).inserted }
                .sorted { $0.capturedAt > $1.capturedAt }
            // Polled: assign only changes so identical samples don't invalidate readers.
            if frames != loaded { frames = loaded }
            // Existing protocol remains usable, but live bytes are rendered by Hybrid.
            let items = loaded.map { PhotoItem(id: $0.id, asset: $0.path, title: "Photo", credit: "") }
            if photos != items { photos = items }
            if availability != .live { availability = .live }
        } catch is CancellationError {
            return
        } catch {
            if !frames.isEmpty { frames = [] }
            if !photos.isEmpty { photos = [] }
            let unavailable = LiveAvailability.unavailable(
                panelFailureReason(error, fallback: "Photos are unavailable."))
            if availability != unavailable { availability = unavailable }
            lock()
        }
    }

    func image(_ photo: LivePhoto) async throws -> Data {
        guard canAccess(photo), frames.contains(photo) else { throw AccessError.locked }
        let revision = generation
        let key = photo.collection + "/" + photo.path
        if let data = await cache.data(for: key) {
            guard canAccess(photo), revision == generation, frames.contains(photo) else { throw AccessError.locked }
            return data
        }
        let data = try await api.image(collection: photo.collection, path: photo.path)
        guard canAccess(photo), revision == generation, frames.contains(photo) else { throw AccessError.locked }
        await cache.insert(data, for: key)
        guard canAccess(photo), revision == generation, frames.contains(photo) else { throw AccessError.locked }
        return data
    }

    func purgeMemory() async {
        await cache.purgeMemory()
    }

    func remove(_ photo: LivePhoto) async { await mutate(photo, clear: false) }
    func clearFilter(_ photo: LivePhoto) async { await mutate(photo, clear: true) }

    /// Removes frames from the gallery immediately; a failed request restores them from the server.
    func hide(_ ids: Set<LivePhoto.ID>) async {
        let hidden = frames.filter { ids.contains($0.id) && $0.collection == "booth-photos" && canAccess($0) }
        guard !hidden.isEmpty else { return }
        let prefix = "booth:"
        error = nil
        contentRevision += 1
        frames.removeAll { photo in hidden.contains { $0.id == photo.id } }
        photos = frames.map { PhotoItem(id: $0.id, asset: $0.path, title: "Photo", credit: "") }
        do {
            try await api.hide(photoIDs: hidden.map { String($0.id.dropFirst(prefix.count)) })
        } catch {
            self.error =
                hidden.count == 1 ? "Couldn’t hide this photo. Try again." : "Couldn’t hide these photos. Try again."
        }
        await refresh()
    }

    private func mutate(_ photo: LivePhoto, clear: Bool) async {
        guard canAccess(photo), photo.collection == "booth-photos", !pending, let group = photo.groupID,
            frames.contains(where: { $0.id == photo.id && $0.groupID == group })
        else { return }
        pending = true
        error = nil
        defer { pending = false }
        do {
            if clear { try await api.clearFilter(groupID: group) } else { try await api.remove(groupID: group) }
            contentRevision += 1
            if clear {
                frames = frames.map {
                    guard $0.groupID == group else { return $0 }
                    return LivePhoto(
                        id: $0.id, collection: $0.collection, path: $0.path,
                        capturedAt: $0.capturedAt, groupID: group, filter: nil)
                }
            } else {
                frames.removeAll { $0.groupID == group }
                photos = frames.map { PhotoItem(id: $0.id, asset: $0.path, title: "Photo", credit: "") }
                await cache.clear()
            }
            await refresh()
        } catch { self.error = "Could not update this capture. Try again." }
    }
    private enum AccessError: Error { case locked }
}
