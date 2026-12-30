import ServiceManagement
import XCTest
@testable import HoldMicMac

final class LoginItemTests: XCTestCase {
    private final class Service: LoginItemService {
        var status: SMAppService.Status = .notRegistered
        var fail = false
        var requests: [Bool] = []

        func register() throws {
            requests.append(true)
            if fail { throw CocoaError(.fileWriteNoPermission) }
            status = .requiresApproval
        }

        func unregister() throws {
            requests.append(false)
            status = .notRegistered
        }
    }

    func testRegistrationIsExplicitAndTracksExternalApproval() {
        let service = Service()
        var login = LoginItem(service: service)
        XCTAssertTrue(service.requests.isEmpty)
        login.setRegistered(true)
        XCTAssertTrue(login.registered)
        XCTAssertEqual(login.status, .requiresApproval)
        login.setRegistered(true)
        service.status = .enabled
        login.refresh()
        XCTAssertEqual(login.status, .enabled)
        login.setRegistered(false)
        XCTAssertFalse(login.registered)
        XCTAssertEqual(service.requests, [true, false])
    }

    func testRegistrationErrorsDoNotPersistAnEnabledPreference() {
        let service = Service()
        service.fail = true
        var login = LoginItem(service: service)
        login.setRegistered(true)
        XCTAssertFalse(login.registered)
        XCTAssertNotNil(login.errorMessage)
        service.status = .notFound
        login.setRegistered(true)
        XCTAssertEqual(service.requests, [true])
        XCTAssertNil(login.errorMessage)
    }
}
