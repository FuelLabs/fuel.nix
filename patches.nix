# This file contains a list of manually defined manifest patches.
# These are used to update or transform manifests to suit the specific needs of each package.
# Patches are applied if their condition is met in the order they are defined in this list.
{pkgs}: let
  forc-plugins = [
    "forc-client"
    "forc-crypto"
    "forc-debug"
    "forc-doc"
    "forc-fmt"
    "forc-lsp"
    "forc-node"
    "forc-tx"
    "forc-migrate"
    "forc-publish"
  ];

  # Picks whichever Darwin SDK (new apple-sdk or legacy apple_sdk) is available.
  resolveDarwinFrameworks = let
    appleFrameworks =
      if (pkgs ? "apple-sdk") && (pkgs."apple-sdk" ? frameworks)
      then pkgs."apple-sdk".frameworks
      else null;

    legacyFrameworks =
      if (pkgs ? darwin) && (pkgs.darwin ? apple_sdk)
      then let
        legacyEval = builtins.tryEval pkgs.darwin.apple_sdk;
      in
        if legacyEval.success && legacyEval.value ? frameworks
        then legacyEval.value.frameworks
        else null
      else null;
  in
    if appleFrameworks != null
    then appleFrameworks
    else if legacyFrameworks != null
    then legacyFrameworks
    else {};

  # Returns the resolved Darwin frameworks matching the requested names.
  addDarwinFrameworks = names: let
    frameworks = resolveDarwinFrameworks;
  in
    pkgs.lib.concatMap
    (
      name:
        if builtins.hasAttr name frameworks
        then [frameworks.${name}]
        else []
    )
    names;
in [
  # By default, most packages have their `Cargo.lock` file in the repo root.
  # We also specify a base, minimum Rust version. This version should never
  # change in order to avoid invalidating the cache for all previously built
  # packages. Instead, if a new version of a fuel package requires a newer
  # version of Rust, we should specify the necessary condition in a new patch
  # to ensure only newer packages use the newer version of Rust.
  {
    condition = m: true;
    patch = m: {
      cargoLock.lockFile = "${m.src}/Cargo.lock";
      meta.homepage = m.src.gitRepoUrl;
      rust = pkgs.rust-bin.stable."1.63.0".default;
    };
  }

  # Packages within the sway and fuel-core repos are normally defined within a
  # subdirectory that is equal to their package name.
  {
    condition = m:
      pkgs.lib.any (url: m.src.gitRepoUrl == url) [
        "https://github.com/fuellabs/sway"
        "https://github.com/fuellabs/fuel-core"
      ];
    patch = m: {
      buildAndTestSubdir = m.pname;
    };
  }

  # From around version 0.19.0 until roughly 2022-09-08, the Sway repo had a
  # workspace-level patch for `mdbook` that pointed to a git repo. This patch
  # provides that git repo's output hash to ensure deterministic builds for
  # commits within that range.
  {
    condition = m:
      m.src.gitRepoUrl
      == "https://github.com/fuellabs/sway"
      && pkgs.lib.versionAtLeast m.version "0.19.0"
      && (m.date <= "2022-09-08" || m.src.rev == "19b9fecdba613a229b7b3c3db7fe86113aefb2fe");
    patch = m: {
      cargoLock.outputHashes = {
        "mdbook-0.4.20" = "sha256-hNyG2DVD1KFttXF4m8WnfoxRjA0cghA7NoV5AW7wZrI=";
      };
      meta.license = pkgs.lib.licenses.asl20;
    };
  }

  # The fuel-core crate requires clang for the rocksdb bindings generation.
  # We also specify `ROCKSDB_LIB_DIR` in order to allow the rocksdb build
  # script to use rocksdb as a dynamic library.
  {
    condition = m: m.pname == "fuel-core";
    patch = m: {
      nativeBuildInputs = (m.nativeBuildInputs or []) ++ [pkgs.clang];
      buildInputs = (m.buildInputs or []) ++ [pkgs.rocksdb];
      LIBCLANG_PATH = "${pkgs.libclang.lib}/lib";
      ROCKSDB_LIB_DIR = "${pkgs.rocksdb}/lib";
    };
  }

  {
    condition = m: m.src.gitRepoUrl == "https://github.com/fuellabs/fuel-core";
    patch = m: {
      doCheck = false; # Already tested at repo, causes longer build times.
    };
  }

  # The `fuel-gql-cli`'s fuel-core subdirectory does not match its binary name,
  # so we specify the correct subdirectory here.
  {
    condition = m: m.pname == "fuel-gql-cli";
    patch = m: {
      buildAndTestSubdir = "fuel-client";
    };
  }

  # Some `forc-pkg` and some crates that depend on it require openssl, so add
  # the required packages.
  {
    condition = m: pkgs.lib.any (n: m.pname == n) (["forc"] ++ forc-plugins);
    patch = m: {
      nativeBuildInputs =
        (m.nativeBuildInputs or [])
        ++ [
          pkgs.perl # for openssl-sys
          pkgs.pkg-config # for openssl-sys
        ];
      buildInputs =
        (m.buildInputs or [])
        ++ [
          pkgs.openssl
        ];
    };
  }

  # `forc-wallet` also requires openssl for building
  {
    condition = m: m.pname == "forc-wallet";
    patch = m: {
      nativeBuildInputs =
        (m.nativeBuildInputs or [])
        ++ [
          pkgs.perl # for openssl-sys
          pkgs.pkg-config # for openssl-sys
        ];
      buildInputs =
        (m.buildInputs or [])
        ++ [
          pkgs.openssl
        ];
    };
  }

  # The forc plugins that reside in the Sway repo are in a dedicated
  # subdirectory.
  {
    condition = m: pkgs.lib.any (n: m.pname == n) forc-plugins;
    patch = m: {
      buildAndTestSubdir = "forc-plugins/${m.pname}";
    };
  }

  # A patch for some `forc-wallet` nightlies whose committed `Cargo.lock` file
  # was out of date.
  {
    condition = m: m.pname == "forc-wallet" && m.version == "0.1.0" && m.date < "2022-09-04";
    patch = m: {
      cargoPatches = [
        ./patch/forc-wallet-0.1.0-update-lock.patch
      ];
      cargoHash = "sha256-LXQaPcpf/n1RRFTQXAP6PexfEI67U2Z5OOW5DzNJvX8=";
      cargoLock = null;
    };
  }

  # A patch for a `fuel-core` and `fuel-gql-cli` nightly whose committed
  # `Cargo.lock` file was out of date.
  {
    condition = m: m.src.gitRepoUrl == "https://github.com/fuellabs/fuel-core" && m.version == "0.10.1" && m.date == "2022-09-07";
    patch = m: {
      cargoPatches = [
        ./patch/fuel-core-0.10.1-nightly-2022-09-08-update-lock.patch
      ];
      cargoHash =
        if m.pname == "fuel-core"
        then "sha256-WyGQWKLVtk+z0mahfve/0SyEW4u1oo3xQOUCYi9CKWM="
        else "sha256-xxFA97O1RX1rR9LGvU7z/4r/8b/VmeMksaoRYTgXcPo=";
      cargoLock = null;
    };
  }

  # We generally appear to require these frameworks on darwin.
  {
    condition = m: pkgs.lib.hasInfix "darwin" pkgs.system;
    patch = m: {
      buildInputs =
        (m.buildInputs or [])
        ++ addDarwinFrameworks ["CoreFoundation" "Security" "SystemConfiguration"];
    };
  }

  # Attempt at solving this:
  # https://github.com/mitchmindtree/fuel.nix/pull/17#issuecomment-1254844214
  {
    condition = m: pkgs.lib.hasInfix "darwin" pkgs.system && m.pname == "fuel-core";
    patch = m: {
      NIX_CFLAGS_COMPILE = pkgs.lib.optionalString pkgs.stdenv.cc.isClang "-Wno-error=unused-private-field -faligned-allocation";
    };
  }

  # `fuel-core` needs Rust 1.64 as of bcb86da09b6fdce09f13ef4181a0ca6461f8e2a8.
  # This changes the Rust used for all pkgs to 1.64 from the day of the commit.
  {
    condition = m: m.date >= "2022-09-23";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.64.0".default;
    };
  }

  # Since this date, `forc-wallet` got some tests that require doing file
  # operations that are unpermitted in Nix's sandbox during a build. These
  # tests are run at `forc-wallet`'s repo CI, so it's fine to disable the check
  # here.
  {
    condition = m: m.pname == "forc-wallet" && m.date >= "2022-10-10";
    patch = m: {
      doCheck = false; # Already tested at repo.
    };
  }

  # forc-wallet 0.16.0+ is built from the forc monorepo where it's in a subdirectory.
  {
    condition = m: m.pname == "forc-wallet" && m.src.gitRepoUrl == "https://github.com/fuellabs/forc";
    patch = m: {
      buildAndTestSubdir = "forc-wallet";
    };
  }

  # forc-crypto 0.71.0+ is built from the forc monorepo where it's in a subdirectory.
  {
    condition = m: m.pname == "forc-crypto" && m.src.gitRepoUrl == "https://github.com/fuellabs/forc";
    patch = m: {
      buildAndTestSubdir = "forc-crypto";
    };
  }

  # forc-node 0.71.0+ is built from the forc monorepo where it's in a subdirectory.
  {
    condition = m: m.pname == "forc-node" && m.src.gitRepoUrl == "https://github.com/fuellabs/forc";
    patch = m: {
      buildAndTestSubdir = "forc-node";
    };
  }

  # forc-client 0.71.0+ is built from the forc monorepo where it's in a subdirectory.
  {
    condition = m: m.pname == "forc-client" && m.src.gitRepoUrl == "https://github.com/fuellabs/forc";
    patch = m: {
      buildAndTestSubdir = "forc-client";
    };
  }

  # forc-node requires clang and rocksdb for fuel-core dependencies.
  {
    condition = m: m.pname == "forc-node";
    patch = m: {
      nativeBuildInputs = (m.nativeBuildInputs or []) ++ [pkgs.clang];
      buildInputs = (m.buildInputs or []) ++ [pkgs.rocksdb];
      LIBCLANG_PATH = "${pkgs.libclang.lib}/lib";
      ROCKSDB_LIB_DIR = "${pkgs.rocksdb}/lib";
      doCheck = false; # Already tested at repo.
    };
  }

  # At some point around this date, Sway LSP started requiring the CoreServices
  # framework on Darwin due to a dependency update. Here we just make it
  # available to all fuel packages going forward.
  {
    condition = m: pkgs.lib.hasInfix "darwin" pkgs.system && m.date >= "2022-10-10";
    patch = m: {
      buildInputs =
        (m.buildInputs or [])
        ++ addDarwinFrameworks ["CoreServices"];
    };
  }

  # Since this date, `forc` got some tests that require doing file operations
  # that are unpermitted in Nix's sandbox during a build. These tests are run
  # at `forc`'s repo CI, so it's fine to disable the check here.
  {
    condition = m: pkgs.lib.any (n: m.pname == n) (["forc"] ++ forc-plugins) && m.date >= "2022-10-31";
    patch = m: {
      doCheck = false; # Already tested at repo.
    };
  }

  # As of 2022-12-17 the fuel-core exe was moved into the `bin` subdirectory.
  # Version 0.15.3 (rev 49e4305fea691bbf293c606334e7b282a54393b3) retains the
  # old directory structure.
  {
    condition = m:
      m.pname
      == "fuel-core"
      && m.date >= "2022-12-17"
      && m.src.rev != "49e4305fea691bbf293c606334e7b282a54393b3";
    patch = m: {
      buildAndTestSubdir = "bin/fuel-core";
    };
  }

  # As of 2022-12-17 the fuel-core-client exe was renamed and moved into the `bin`
  # subdirectory.
  # Version 0.15.3 (rev 49e4305fea691bbf293c606334e7b282a54393b3) retains the
  # old directory structure.
  {
    condition = m: m.pname == "fuel-core-client";
    patch = m: {
      buildAndTestSubdir =
        if m.src.rev == "49e4305fea691bbf293c606334e7b282a54393b3"
        then "fuel-client"
        else "bin/fuel-core-client";
    };
  }

  # For a short while around version 0.33.0 (roughly 2023-01-14 to 2023-01-18),
  # the Sway repo had a git dependency on the ethabi-18.0.0 crate. This was
  # removed in favour of using our own crate.
  {
    condition = m:
      m.src.gitRepoUrl
      == "https://github.com/fuellabs/sway"
      && pkgs.lib.versionAtLeast m.version "0.33.0"
      && (m.date >= "2023-01-14" || m.src.rev == "a0be5f2cbe0bf7a6d008a2210920da9d4ff5dbae")
      && m.date < "2023-01-18";
    patch = m: {
      cargoLock.outputHashes =
        (m.cargoLock.outputHashes or {})
        // {
          "ethabi-18.0.0" = "sha256-N5bjuJoGYzcnfQg5pe79joUI2gOPAd9tcSvrBOYv5rc=";
        };
    };
  }

  # `fuel-storage` needs Rust 1.65 as of
  # cc11d3184c78401436d984e660748c9a9ed3df88 due to its use of generic
  # associated types. This changes the Rust used for all pkgs to 1.65 from the
  # day of the commit.
  {
    condition = m: m.date >= "2023-01-13";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.65.0".default;
    };
  }

  # `fuel-core` crates need Rust 1.67 as of
  # `580b2212bd5fa9870c9fef11e0ad72f373925e78` due to use of `checked_ilog` in
  # `fuel-vm` 0.25.3.
  {
    condition = m: m.date >= "2023-02-03" || m.src.rev == "580b2212bd5fa9870c9fef11e0ad72f373925e78";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.67.0".default;
    };
  }

  # `forc-client` requires Rust 1.68 as of 0.40.1.
  {
    condition = m: m.date >= "2023-05-30";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.68.0".default;
    };
  }

  # `forc` requires Rust 1.70 as of ~2023-07-01.
  {
    condition = m: m.date >= "2023-07-01";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.70.0".default;
    };
  }

  # `fuel-tx` requires Rust 1.73 as of ~2023-11-15 due to use of `div_ceil`.
  {
    condition = m: m.date >= "2023-11-15";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.73.0".default;
    };
  }

  # `forc-client` requires Rust 1.74 as of
  # 3fcb76cfb2ad4e4d1987f7f978aa594fd0ce02c5 due to use of `fuels-core v0.54.0`.
  {
    condition = m: m.date >= "2024-01-04";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.74.0".default;
    };
  }

  # `sway-core` requires Rust 1.76 as of
  # c18797fd04f210d6f2f25415536685e63cbd1cc5 due to use of `std::hash::DefaultHasher`.
  {
    condition = m: m.date >= "2024-03-11";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.76.0".default;
    };
  }

  # `fuel-core-client` requires wasm32-unknown-unknown target to be added as of ~2024-04-01.
  {
    condition = m: m.date >= "2024-04-13";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.76.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `fuels-rs` requires Rust 1.79 as of v0.66.0 due to the use of `path::absolute`.
  {
    condition = m: m.date >= "2024-08-08";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.79.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `fuel-core` requires Rust 1.81 as of v0.40.2.
  {
    condition = m: m.date >= "2024-12-30";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.81.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `forc.pub` requires Rust 1.82.
  {
    condition = m: m.date >= "2025-02-23";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.82.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `fuel-core` requires Rust 1.85 as of `2a7e031fca28c751215030f719c99cb6a82d30f3`.
  {
    condition = m: m.date >= "2025-04-10";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.85.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `fuel-core` requires Rust 1.86 as of `6a1e1620501f4be63e23199ebca9c3fb521e3050`.
  {
    condition = m: m.date >= "2025-05-26";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.86.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `sway` requires Rust 1.90 as of `14bb898f3bc4d0d5690f3ca94a040696054e4ca9`.
  {
    condition = m: m.date >= "2025-10-01";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.90.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `fuel-core` bumped its toolchain to Rust 1.93 in `e9f8651b050dd5...`.
  # That commit first appears in nightly manifests dated 2026-03-05.
  {
    condition = m:
      m.src.gitRepoUrl
      == "https://github.com/fuellabs/fuel-core"
      && m.date >= "2026-03-05";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.93.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `sway` (v0.71.0) and `forc` (#234) updated `fuel-core`/`fuel-vm`/`fuels-rs`
  # dependencies that require Rust 1.93.
  {
    condition = m: m.date >= "2026-04-01";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.93.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }

  # `fuel-core` bumped its toolchain to Rust 1.95 in `93a5400ecee3f3...` (2026-11-06),
  # and `sway` bumped to Rust 1.95 in `080135433370bb...` (v0.73.1, 2026-12-15).
  {
    condition = m: m.date >= "2026-11-06";
    patch = m: {
      rust = pkgs.rust-bin.stable."1.95.0".default.override {
        targets = ["wasm32-unknown-unknown"];
      };
    };
  }
]
