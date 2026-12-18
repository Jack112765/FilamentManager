import Darwin
import Foundation

/// 局域网内只读探测 K2 Moonraker HTTP 服务的轻量发现器（不走代理，仅访问 /printer/info）。
enum K2LANDiscovery {
    static func localIPv4SubnetPrefix() -> (prefix: String, selfLastOctet: Int)? {
        var addressList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addressList) == 0, let firstAddress = addressList else {
            return nil
        }
        defer { freeifaddrs(addressList) }

        var candidates: [(interface: String, prefix: String, lastOctet: Int)] = []
        var pointer: UnsafeMutablePointer<ifaddrs>? = firstAddress
        while let current = pointer {
            let interface = current.pointee
            pointer = interface.ifa_next

            let flags = Int32(interface.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = interface.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET)
            else { continue }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let ipBytes = hostname.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let ip = String(decoding: ipBytes, as: UTF8.self)
            let parts = ip.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 4, isPrivateLANAddress(parts) else { continue }

            let name = String(cString: interface.ifa_name)
            candidates.append((name, "\(parts[0]).\(parts[1]).\(parts[2])", parts[3]))
        }

        let preferredOrder = ["en0", "en1"]
        let sorted = candidates.sorted { left, right in
            let leftRank = preferredOrder.firstIndex(of: left.interface) ?? Int.max
            let rightRank = preferredOrder.firstIndex(of: right.interface) ?? Int.max
            return leftRank < rightRank
        }
        guard let selected = sorted.first else { return nil }
        return (selected.prefix, selected.lastOctet)
    }

    static func discoverFirstPrinter(port: Int = 4408) async throws -> (host: String, hostname: String?)? {
        try Task.checkCancellation()
        guard (1...65_535).contains(port),
              let subnet = localIPv4SubnetPrefix()
        else { return nil }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 0.65
        configuration.timeoutIntervalForResource = 0.85
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let targets = (1...254)
            .filter { $0 != subnet.selfLastOctet }
            .map { "\(subnet.prefix).\($0)" }

        let batchSize = 32
        for start in stride(from: 0, to: targets.count, by: batchSize) {
            try Task.checkCancellation()
            let end = min(start + batchSize, targets.count)
            let batch = Array(targets[start..<end])

            let match: (host: String, hostname: String?)? = await withTaskGroup(
                of: (host: String, hostname: String?)?.self
            ) { group in
                for ip in batch {
                    group.addTask {
                        guard !Task.isCancelled,
                              let url = URL(string: "http://\(ip):\(port)/printer/info")
                        else { return nil }
                        var request = URLRequest(url: url)
                        request.httpMethod = "GET"
                        request.timeoutInterval = 0.65
                        guard let (data, response) = try? await session.data(for: request),
                              let http = response as? HTTPURLResponse,
                              (200..<300).contains(http.statusCode),
                              let decoded = try? JSONDecoder().decode(
                                MoonrakerPrinterInfoResponse.self,
                                from: data
                              )
                        else { return nil }
                        return (ip, decoded.result.hostname)
                    }
                }

                for await item in group {
                    if let item {
                        group.cancelAll()
                        return item
                    }
                }
                return nil
            }
            try Task.checkCancellation()
            if let match { return match }
        }
        try Task.checkCancellation()
        return nil
    }

    private static func isPrivateLANAddress(_ octets: [Int]) -> Bool {
        guard octets.count == 4 else { return false }
        let a = octets[0]
        let b = octets[1]
        if a == 127 { return false }
        if a == 169 && b == 254 { return false }
        if a == 198 && (b == 18 || b == 19) { return false }
        if a == 10 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        return false
    }
}
