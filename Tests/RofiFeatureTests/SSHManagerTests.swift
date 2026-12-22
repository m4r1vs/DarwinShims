import Foundation
import Testing
@testable import RofiFeature

@Suite struct SSHManagerTests {
    @Test func listsHostsWithoutPatterns() throws {
        let configContent = """
        # Sample SSH Config File
        Host production-server
            HostName 192.168.1.100
            User admin
            Port 22

        # Multiple hosts on single line
        Host web-app-01 web-app-02 db-master-01
            User deploy

        # Wildcards that MUST be filtered out:
        Host *
            ServerAliveInterval 60
            ServerAliveCountMax 3

        Host *.compute.internal
            IdentityFile ~/.ssh/internal.pem

        Host staging-??
            User test

        # Commented out host
        # Host commented-host

        Host my-bastion
            HostName bastion.corp.com
        """

        let knownHostsContent = """
        # Real-world known_hosts format
        github.com,140.82.121.4 ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQW6aw8qP...
        [ssh.gitlab.com]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6...
        production-server ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI...
        |1|hashedentry123456= ssh-rsa AAAAB3...
        * ssh-ed25519 AAAAC3NzaC1l...
        ?.example.com ssh-rsa AAAAB3...
        # comment line
        """

        let hosts = SSHManager.hosts(config: configContent, knownHosts: knownHostsContent)

        // Verification checks:
        #expect(hosts.contains("production-server"), "Host 'production-server' extracted")
        #expect(hosts.contains("web-app-01"), "Host 'web-app-01' extracted from multi-host line")
        #expect(hosts.contains("web-app-02"), "Host 'web-app-02' extracted from multi-host line")
        #expect(hosts.contains("db-master-01"), "Host 'db-master-01' extracted from multi-host line")
        #expect(hosts.contains("my-bastion"), "Host 'my-bastion' extracted")

        // Wildcard exclusion checks:
        #expect(!hosts.contains("*"), "Wildcard 'Host *' is EXCLUDED")
        #expect(!hosts.contains("*.compute.internal"), "Pattern 'Host *.compute.internal' is EXCLUDED")
        #expect(!hosts.contains("staging-??"), "Pattern 'Host staging-??' is EXCLUDED")
        #expect(!hosts.contains("commented-host"), "Commented host '# Host commented-host' is EXCLUDED")
        #expect(!hosts.contains("User"), "Keyword 'User' is not extracted as a host")
        #expect(!hosts.contains("HostName"), "Keyword 'HostName' is not extracted as a host")

        // known_hosts checks:
        #expect(hosts.contains("github.com"), "known_hosts: 'github.com' extracted")
        #expect(hosts.contains("140.82.121.4"), "known_hosts: '140.82.121.4' extracted from comma-separated list")
        #expect(hosts.contains("ssh.gitlab.com"), "known_hosts: '[ssh.gitlab.com]:2222' port brackets stripped to 'ssh.gitlab.com'")
        #expect(!hosts.contains("|1|hashedentry123456="), "known_hosts: Hashed hosts '|1|...' EXCLUDED")

        // Deduplication check:
        // 'production-server' appeared in both config and known_hosts
        let prodCount = hosts.filter { $0 == "production-server" }.count
        #expect(prodCount == 1, "'production-server' appears EXACTLY ONCE (proper deduplication)")
    }
}
