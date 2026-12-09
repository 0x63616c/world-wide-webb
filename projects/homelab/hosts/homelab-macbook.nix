{ config, lib, ... }: {
  imports = [
    ../modules/rex.nix
    ../modules/coding.nix
  ];
  networking.hostName = "homelab-macbook";
  users.knownUsers = [ "coding" ];
  users.users.coding = {
    uid = 502;
    gid = 20; # staff, without administrator membership
    description = "Coding";
    home = "/Users/coding";
    createHome = true;
    isHidden = false;
  };
  homelab.sshUsers.coding = config.homelab.authorizedKeys;
  # Remote Login's PAM access list is separate from OpenSSH's AllowUsers.
  # An absent access group means all users are already permitted by macOS.
  system.activationScripts.users.text = lib.mkAfter ''
    if /usr/bin/dscl . -read /Groups/com.apple.access_ssh >/dev/null 2>&1; then
      /usr/sbin/dseditgroup -o edit -a coding -t user com.apple.access_ssh
    fi
  '';
  # tailscaled's confined DNS writer rejects a symlink out of /etc/resolver.
  environment.etc."resolver/ts.net".enable = lib.mkForce false;
  # Idle sleep settings alone did not keep the closed-lid node awake on AC.
  launchd.daemons.homelab-awake.serviceConfig = {
    ProgramArguments = [
      "/usr/bin/caffeinate"
      "-s"
    ];
    UserName = "root";
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 30;
  };
  # Owner reports M2 / 32 GB / approximately 500 GB / macOS 27.2. Check free space locally.
  # Runner pool and coding host; homelab.json assigns it no services.
  homelab.updates.enable = true;
  # Both hosts use the transactional updater; here it has no services to reconcile.
  homelab.updates.stateful.enable = true;
  homelab.runners = {
    enable = true;
    # One macOS guest and half the budget: the host runners below take the rest.
    maxConcurrentJobs = 3;
    cpuBudget = 6;
    memoryBudgetMiB = 12288;
    tart.maxMacOSGuests = 1;
    linux = {
      enable = true;
      image = "ghcr.io/0x63616c/homelab-linux-runner@sha256:3c7defd1a13e63560c36523dbdbe25a3ef11e1f264390447c27d5c474e7ca6a2";
      routingAuditApproved = true;
      cpu = 2;
      memoryMiB = 4096;
      diskGrowthBytes = 25769803776;
    };
    admissionEnabled = true;
    githubAppId = "5662381";
    repositories."0x63616c/world-wide-webb" = {
      repositoryId = 1260632595;
      installationId = 179726287;
      runnerGroupId = 1;
      trustApproved = true;
    };
    # Xcode 27.2 candidate; promote only after the held-pool runtime canary.
    image = "ghcr.io/cirruslabs/macos-tahoe-xcode@sha256:f8315a2f627daf64ab2c4e11d29a4d267953902a16151ee28fcdd7185927c317";
    cpu = 4;
    memoryMiB = 8192;
    # Measured after caching the image: 171 GiB free on this test host.
    admissionFreeBytes = 150323855360; # 140 GiB
    emergencyFreeBytes = 85899345920; # 80 GiB
  };
  # vov's iOS check (TCKT-355): two persistent runners on the host itself, as the
  # non-admin _hostrunner, each with its own fixed dev slot so their Simulators
  # and ports never meet. Registered once by hand, so no GitHub credential is on
  # the host; they hold no release secret (docs/host-runners.md).
  homelab.hostRunners = {
    enable = true;
    repository = "Virtual-Outfit-Vault/vov";
    labels = [ "vov-macos" ];
    runners."homelab-macbook-vov-1".environment.VOV_SLOT = "1";
    runners."homelab-macbook-vov-2".environment.VOV_SLOT = "2";
    secretFiles.BUILD_INPUTS_R2_READ_CREDENTIALS_FILE = "build-inputs-r2-read";
    secretsFile = ../secrets/homelab-macbook-host-runners.sops.yaml;
    # The LAN router, which DHCP hands the MacBook as its resolver (the gateway
    # the Mini declares for Home Assistant), and Tailscale's MagicDNS.
    resolvers = [
      "192.168.0.1"
      "100.100.100.100"
      "fd7a:115c:a1e0::53"
    ];
  };
  # vov's TestFlight builds (TCKT-357): one runner on the host as the non-admin
  # _vovrelease, in the vov-testflight runner group, which GitHub limits to vov's
  # testflight workflow on main; its job-started hook refuses anything but a
  # push to main or a scheduled or hand-started run of that workflow on main.
  # Its own dev slot, signing keychain and the ios-build sops tier's age key,
  # none of which _hostrunner's pull-request jobs can reach
  # (docs/release-runner.md).
  homelab.releaseRunner = {
    enable = true;
    name = "homelab-macbook-vov-release";
    repository = "Virtual-Outfit-Vault/vov";
    runnerGroup = "vov-testflight";
    labels = [ "vov-macos-release" ];
    ref = "refs/heads/main";
    workflows = [
      ".github/workflows/testflight.yml"
      ".github/workflows/ios-build.yml"
    ];
    events = [
      "push"
      "schedule"
      "workflow_dispatch"
    ];
    environment.VOV_SLOT = "3";
    secretFiles = {
      SOPS_AGE_KEY_FILE = "vov-ios-build-age-key";
      BUILD_INPUTS_R2_READ_CREDENTIALS_FILE = "build-inputs-r2-read";
    };
    secretsFile = ../secrets/homelab-macbook-release-runner.sops.yaml;
  };
  homelab.monitoring.agent = {
    enable = true;
    listenAddress = "100.96.15.83";
  };
}
