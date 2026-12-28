import Testing
@testable import Plume

/// Puts the floating controls of a call away while the call goes on.
@MainActor struct HiddenCallTests {
    private let page = PageNavigation()

    private func call(_ resource: DeviceRequest.Resource = .both) throws -> DeviceRequest {
        page.location = .web(try #require(AddressInput.destination("calls.example")), secure: true)
        page.reserveCall = { true }
        return try #require(
            DeviceRequest(
                location: page.location, origin: "calls.example", frame: "calls.example", embedded: false,
                resource: resource))
    }

    @Test func `Hiding the controls leaves the call as it was`() throws {
        #expect(page.beginCall(try call()))
        page.camera = true
        page.microphone = true
        page.hidesCall = true
        #expect(page.hasCall && page.camera && page.microphone && page.cameraAccess && page.microphoneAccess)
        var ended = 0
        page.endCallDocument = { ended += 1 }
        page.endCall()
        #expect(ended == 1)
    }

    @Test func `Another device in the same call shows them again`() throws {
        #expect(page.beginCall(try call(.microphone)))
        page.hidesCall = true
        #expect(page.beginCall(try call(.camera)))
        #expect(!page.hidesCall)
    }

    @Test func `A new call shows them again`() throws {
        #expect(page.beginCall(try call()))
        page.hidesCall = true
        page.revoke()
        #expect(!page.hasCall && !page.hidesCall)
        #expect(page.beginCall(try call()))
        #expect(!page.hidesCall)
    }
}
