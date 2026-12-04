# The official runner, unpacked read-only, for the runners installed on the host
# itself (modules/host-runners.nix, modules/release-runner.nix). Each runner runs
# a root-owned copy: the runner keeps its registration beside its own binaries
# and resolves symlinks to them, so it cannot run from the store itself.
{ pkgs }:
let
  runnerPackage = import ../packages/runner.nix { inherit pkgs; };
in
pkgs.runCommand "actions-runner-${runnerPackage.runnerVersion}" { } ''
  mkdir "$out"
  tar -xzf ${runnerPackage.runnerArchive} -C "$out"
''
