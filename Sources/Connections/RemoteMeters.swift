import Foundation

// A separate channel on the user's open SSH transport. Never derive a command
// destination from the terminal title or the remote end of a TCP socket.
final class SessionControl {
    let path: String
    init?() {
        var pattern = Array("/tmp/phoshor-XXXXXXXX".utf8CString)
        guard mkdtemp(&pattern) != nil else { return nil }
        path = String(cString: pattern) + "/control"
    }

    deinit {
        unlink(path)
        rmdir((path as NSString).deletingLastPathComponent)
    }
}

struct RemoteMeters: Equatable {
    let cpu: Int?
    let ram: Int?
    let gpu: Int?
    let disk: Int?

    init?(_ output: String) {
        guard let row = output.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix("PH_METERS ") }) else {
            return nil
        }
        let fields = row.split(separator: " ")
        guard fields.count == 5 else { return nil }
        func percentage(_ index: Int) -> Int? {
            guard let value = Int(fields[index]), (0...100).contains(value) else { return nil }
            return value
        }
        cpu = percentage(1)
        ram = percentage(2)
        gpu = percentage(3)
        disk = percentage(4)
        if cpu == nil && ram == nil && gpu == nil && disk == nil { return nil }
    }

    // Values are percentages. CPU is a one-second delta, memory excludes
    // reclaimable pages on Linux, and disk usage refers to the root filesystem.
    static let script = #"""
        export LC_ALL=C
        gpu=
        case "$(uname -s)" in
          Linux)
            cpu=$({ head -1 /proc/stat; sleep 1; head -1 /proc/stat; } | awk '
              $1=="cpu" {
                t=$2+$3+$4+$5+$6+$7+$8+$9; i=$5+$6
                if (NR==2 && t>total) printf "%.0f", 100*(1-(i-idle)/(t-total))
                total=t; idle=i
              }')
            ram=$(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2; found=1}
              END {if (t && found) printf "%.0f",100*(t-a)/t}' /proc/meminfo)
            if command -v nvidia-smi >/dev/null 2>&1; then
              gpu=$(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits |
                awk '/^[0-9]+$/ {sum+=$1; n++} END {if(n) printf "%.0f",sum/n}')
            fi ;;
          Darwin)
            cpu=$(top -l 2 -s 1 -n 0 | awk '/^CPU usage:/ {idle=$(NF-1)} END {if (idle!="") printf "%.0f",100-idle}')
            ram=$(vm_stat | awk 'NR==1 {page=$8} /^Pages (active|wired down|occupied by compressor):/ {used+=$NF}
              END {if (page && used && total) printf "%.0f",100*page*used/total}' total="$(sysctl -n hw.memsize)") ;;
          *) exit 1 ;;
        esac
        disk=$(df -Pk / | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
        printf 'PH_METERS %s %s %s %s\n' "${cpu:--}" "${ram:--}" "${gpu:--}" "${disk:--}"
        """#

    static func read(_ control: SessionControl) -> RemoteMeters? {
        // Ignore local config for this secondary channel. If the socket goes
        // away, fail closed instead of attempting a second login.
        let args = [
            "-F", "/dev/null", "-S", control.path, "-T", "-o", "BatchMode=yes",
            "-o", "ProxyCommand=/usr/bin/false", "phoshor.invalid", "sh -c " + Shell.quote(script),
        ]
        guard let data = ConnectionTool.output("/usr/bin/ssh", args, limit: 8192) else { return nil }
        return RemoteMeters(String(decoding: data, as: UTF8.self))
    }
}
