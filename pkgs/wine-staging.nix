# pkgs/wine-staging.nix — Wine staging at a version that can read the CD drives.
#
# nixpkgs has 11.21, which can't (WineHQ 60527; 11.20 can't either). EAC needs it.
# Steps aside by itself once nixpkgs is as new. Not bumped unattended: following
# the newest release would have taken 11.20. Run sptest on both drives first.
{ lib, fetchurl, fetchFromGitLab, wineWow64Packages }:
let
  version = "11.23";
  hash = "sha256-s+7uiDc4Oz7vtl5blYUaJWjR3FRwLLEAIH3QCCsaIn8=";
  stagingHash = "sha256-JphzwUoaKzrVhH8Kb5hmATuEoQw0uHnGUKDJg4mK3DM=";
  base = wineWow64Packages.staging;
  bump = old: fetchurl {
    url = "https://dl.winehq.org/wine/source/${lib.versions.major version}.x/wine-${version}.tar.xz";
    inherit hash;
  } // {
    inherit version;
    inherit (old) patches gecko32 gecko64 mono updateScript;
    staging = fetchFromGitLab {
      domain = "gitlab.winehq.org";
      owner = "wine";
      repo = "wine-staging";
      rev = "v${version}";
      hash = stagingHash;
    } // { inherit version; inherit (old.staging) disabledPatchsets; };
  };
  bumped = base.override (old: {
    callPackage = fn: args:
      let r = old.callPackage fn args;
      in if builtins.isPath fn && baseNameOf fn == "sources.nix" then r // { unstable = bump r.unstable; } else r;
  });
in
if lib.versionAtLeast base.version version then base
# nixpkgs moved its Wine files: without this the bump would silently not happen.
else assert lib.assertMsg (bumped.version == version) "wine-staging override no longer applies"; bumped
