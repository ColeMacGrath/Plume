import Network

extension ProxyConfiguration {
    /// A route to this device’s own discard port, which no program answers, so nothing ever leaves the device.
    ///
    /// The connection is refused at once and there is no other way out.
    nonisolated static var nowhere: ProxyConfiguration {
        var route = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: 9), tlsOptions: nil)
        route.allowFailover = false
        return route
    }
}
