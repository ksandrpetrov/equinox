import ServiceManagement

enum LaunchAtLogin {
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static func isRegistered(_ status: SMAppService.Status) -> Bool {
        status == .enabled || status == .requiresApproval
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        if enabled {
            if !isRegistered(status) {
                try SMAppService.mainApp.register()
            }
        } else {
            if status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
        }
        return status
    }
}
