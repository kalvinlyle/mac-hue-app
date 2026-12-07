import AppKit
import Foundation
import LumenCore

@main
struct LumenCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {
            printUsage()
            return
        }

        switch command {
        case "discover":
            print("Scanning local network via Bonjour (_hue._tcp) & Hue Cloud…")
            let client = HueCLIPv2Client()
            let found = await client.discoverBridges(timeoutSeconds: 2.5)
            if found.isEmpty {
                print("No Philips Hue Bridges discovered on this network.")
            } else {
                for b in found {
                    print("• \(b.name) — \(b.ipAddress) (\(b.source))")
                }
            }

        case "circadian":
            let hour = args.dropFirst().first.flatMap(Double.init) ?? currentHour()
            let t = CircadianEngine.target(forHour: hour)
            print("Circadian target for \(t.formattedTime): \(t.kelvin)K · \(t.brightness)% (\(t.hexColor))")

        case "all-off":
            openLumenURL("lumen://all-off")

        case "scene":
            guard args.count >= 2 else {
                print("Usage: lumen-cli scene <SceneName> [--room <RoomName>]")
                return
            }
            let sceneName = args[1]
            let roomName = value(after: "--room", in: args) ?? ""
            var comps = URLComponents(string: "lumen://scene")!
            comps.queryItems = [
                URLQueryItem(name: "name", value: sceneName),
                URLQueryItem(name: "room", value: roomName)
            ]
            if let str = comps.url?.absoluteString {
                openLumenURL(str)
            }

        case "room":
            guard args.count >= 2 else {
                print("Usage: lumen-cli room <RoomName> [--brightness <1-100>]")
                return
            }
            let roomName = args[1]
            var items = [URLQueryItem(name: "name", value: roomName)]
            if let bri = value(after: "--brightness", in: args) {
                items.append(URLQueryItem(name: "brightness", value: bri))
            }
            var comps = URLComponents(string: "lumen://room")!
            comps.queryItems = items
            if let str = comps.url?.absoluteString {
                openLumenURL(str)
            }

        default:
            printUsage()
        }
    }

    private static func value(after flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func currentHour() -> Double {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return Double(comps.hour ?? 12) + Double(comps.minute ?? 0) / 60.0
    }

    private static func openLumenURL(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        let ok = NSWorkspace.shared.open(url)
        print(ok ? "Dispatched: \(urlString)" : "Could not open \(urlString) — make sure Lumen.app is installed.")
    }

    private static func printUsage() {
        print("""
        Lumen CLI — Local Philips Hue Control for macOS
        Usage:
          lumen-cli discover
          lumen-cli circadian [hour]
          lumen-cli scene "<Scene Name>" [--room "<Room Name>"]
          lumen-cli room "<Room Name>" [--brightness <1-100>]
          lumen-cli all-off
        """)
    }
}
