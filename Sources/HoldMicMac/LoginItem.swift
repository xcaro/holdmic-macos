import ServiceManagement

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

/// The macOS registration is authoritative, including changes in System Settings.
public struct LoginItem {
    private let service: LoginItemService
    public private(set) var status: SMAppService.Status
    public private(set) var errorMessage: String?

    public init() {
        self.init(service: SMAppService.mainApp)
    }

    init(service: LoginItemService) {
        self.service = service
        status = service.status
    }

    public var registered: Bool {
        status == .enabled || status == .requiresApproval
    }

    public mutating func refresh() {
        let current = service.status
        if current != status { errorMessage = nil }
        status = current
    }

    public mutating func setRegistered(_ enabled: Bool) {
        refresh()
        guard registered != enabled, status != .notFound else { return }
        errorMessage = nil
        do {
            if enabled { try service.register() }
            else { try service.unregister() }
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }
}
