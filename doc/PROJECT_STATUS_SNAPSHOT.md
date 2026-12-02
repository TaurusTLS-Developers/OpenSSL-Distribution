# 🧭 OpenSSL CI/CD Distribution — Master Context Recovery & Project Status Snapshot

> **Purpose of this document:**  
> This document serves as the **authoritative project state snapshot and architectural recovery ledger** for the `TaurusTLS-Developers/OpenSSL-Distribution` repository. If conversation context is lost, reset, or transferred to another agent or engineer, this document contains all the necessary operational state, architectural decisions, tribal knowledge, and implementation details required to instantly resume work without regression.

---

## 📌 Quick Navigation
1. [Executive Summary & Repository Identity](#1-executive-summary--repository-identity)
2. [Current Project State & Progress Ledger](#2-current-project-state--progress-ledger)
3. [Architectural Approach & Non-Negotiable Invariants](#3-architectural-approach--non-negotiable-invariants)
4. [Windows ARM64X Dual-Architecture Deep-Dive](#4-windows-arm64x-dual-architecture-deep-dive)
5. [Windows HybridCRT & Parallel Compilation Engine](#5-windows-hybridcrt--parallel-compilation-engine)
6. [Windows Installers Architecture (InnoSetup, MSIX, WiX v5)](#6-windows-installers-architecture-innosetup-msix-wix-v5)
7. [Cross-Platform & Mobile Pipelines (macOS, Linux, Android, iOS)](#7-cross-platform--mobile-pipelines-macos-linux-android-ios)
8. [Code Signing (Azure Trusted Signing) & Security Model](#8-code-signing-azure-trusted-signing--security-model)
9. [Release Automation, Metadata Handoff & Upstream Tracking](#9-release-automation-metadata-handoff--upstream-tracking)
10. [Repository Directory & Script Inventory](#10-repository-directory--script-inventory)
11. [Local Execution Engine (`run_local.ps1` & Incus in WSL2)](#11-local-execution-engine-run_localps1--incus-in-wsl2)
12. [Tribal Knowledge, Edge Cases & Troubleshooting Matrix](#12-tribal-knowledge-edge-cases--troubleshooting-matrix)
13. [Next Action Items & Pending Roadmap](#13-next-action-items--pending-roadmap)

---

## 1. Executive Summary & Repository Identity

* **Repository:** `https://github.com/TaurusTLS-Developers/OpenSSL-Distribution.git`
* **Maintainers:** TaurusTLS Developers (Delphi / Embarcadero TLS ecosystem).
* **Primary Objective:** Build, digitally sign, package, and distribute highly optimized, self-contained binaries of OpenSSL 3.x and 4.x across all major desktop and mobile platforms.
* **Core Value Propositions:**
  1. **Zero External Runtime Dependencies on Windows:** Uses **HybridCRT** (`config/99-win-hybridcrt.conf`), combining static MSVC runtime (`/MT`) with the universal dynamic Windows C Runtime (`ucrtbase.dll`), completely eliminating `vcruntime140.dll` dependency hell.
  2. **True ARM64X Dual-Architecture PE Binaries on Windows ARM64:** Consolidates Native ARM64 and ARM64EC (x64-compatible) slices into single DLLs and static libraries.
  3. **Universal macOS Mach-O Fat Binaries:** Unified `x86_64` + `arm64` libraries with full `@rpath` and `@loader_path` relocatability.
  4. **Android 16KB Page Alignment:** Compliance with Google Play Android 15+ 16K memory page size constraints.
  5. **4 Distribution Formats:** Portable ZIP archives, InnoSetup multi-arch `.exe`, MSIX Framework packages, and WiX Toolset v5 `.msi` installers.
  6. **Enterprise Code Signing:** Seamless integration with Microsoft Azure Trusted Signing (Artifact Signing).

---

## 2. Current Project State & Progress Ledger

### Git Baseline & Recent Commits
* **Active Branch:** `main` (tracked to `origin/main`).
* **Recent Merged Pull Requests & Milestones:**
  * **PR #170 (`fix_WinARM64`):** Fixed ARM64X DLL name resolution to preserve original version suffix when fusing ARM64X DLLs.
  * **Commit `3a4884f`:** Logically grouped input parameters in `.github/workflows/build-openssl.yml`.
  * **PR #167 (`legacy-providers`):** Enabled legacy provider support and harvested static/import libraries across platforms (`liblegacy.lib`, `legacy.dll`).
  * **PR #165 (`ubuntu_runner_image-stick`):** Pinned CI runner to `ubuntu-24.04` to prevent breaking changes from upstream runner image upgrades.
  * **PR #159 (`build-refactor`):** Major milestone completing the migration from monolithic YAML workflows to the **Orchestrator + Script Library Pattern**.

### Master Refactoring Plan Status (`doc/Refactoring_Plan.md`)
| Phase | Scope | Status | Notes |
| :--- | :--- | :--- | :--- |
| **Phase 0** | Decompose monolithic workflow into Orchestrator + Script Library | **DONE** | Converted `build-openssl.yml` into a lightweight coordinator calling external scripts. |
| **Phase 1** | Migration & 2-Digit Directory Reorganization | **DONE** | Created `scripts/00_validate_version` through `scripts/09_cleanup_artifacts` and `scripts/common`. |
| **Phase 2** | State Emulation & Common Helper Library | **DONE** | Standardized `$GITHUB_OUTPUT`, `$GITHUB_ENV`, `vswhere.exe` resolution, and Azure signing helpers. |
| **Phase 3** | Local Runner Emulator (`run_local.ps1`) & Incus | **IN PROGRESS** | `run_local.ps1` runs scripts and jobs. Incus container automation in WSL2 and mock artifact staging folder handoff are being refined. |
| **Phase 4** | Workflow Orchestrator Integration | **DONE** | Added UI toggles, universal `build-metadata`, dynamic matrix filtering, `build-openssl-release.yml`, `check-upstream.yml`, and resilient `publish-release.yml`. |
| **Phase 5** | Documentation & Final Validation | **IN PROGRESS** | Updated `MAINTAINING.md`, created this Master Snapshot; final README updates and end-to-end dry-run pending. |

### Local Test Fixtures & Working State
* Directory `local/` contains local test fixtures from recent runs:
  * `local/InnoSetup/`: Test scripts (`openssl-installer-test.iss`, `openssl.ps1`) used to validate InnoSetup compilation and Pascal scripting rules locally.
  * `local/redist/`: Real pre-staged binaries for `x64`, `x86`, and `arm64` (including `libcrypto.dll`, `libssl.dll`, engines, providers, headers, and static/import `.lib` files) used for offline testing of installers without running full 30-minute cloud compilations.

---

## 3. Architectural Approach & Non-Negotiable Invariants

The repository follows the **Orchestrator + Script Library Pattern** built around a 5-stage **Fan-Out / Fan-In** model:

```
┌─────────────────────────────────────────────────────────────────────────────┐
│ 0. Validate Inputs & Dynamic Matrix (validate-version)                      │
│    - Evaluates inputs, checks OpenSSL EOL, generates dynamic JSON matrices │
│    - Deterministically resolves Commit SHA via git ls-remote                │
│    - Unconditionally uploads build-metadata (version.txt)                   │
└──────────────────────────────────────┬──────────────────────────────────────┘
                                       │
                                       ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│ 1. Build Common Assets (build-common-assets)                                │
│    - C Headers (include/), HTML Docs (doc/), README.txt, LICENSE.txt/.rtf   │
└──────────────────────────────────────┬──────────────────────────────────────┘
                                       │
                                       ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│ 2. Compile Binaries (Fan-Out Matrix)                                        │
│    2a. Parallel Matrix: Win x64/x86, Linux x64/arm64, macOS, Android, iOS   │
│    2b. Compile Windows ARM64X Slices (Native ARM64 + ARM64EC in parallel)   │
│    2c. Merge & Sign ARM64X (Fuse static libs & link dual-mode ARM64X DLLs)  │
└──────────────┬───────────────────────┼───────────────────────┬──────────────┘
               │                       │                       │
               ▼                       ▼                       ▼
┌───────────────────────────┐ ┌─────────────────────────┐ ┌───────────────────┐
│ 3a. InnoSetup Installer   │ │ 3b. MSIX Frameworks    │ │ 4. Package Release│
│ Multi-Arch EXE Setup      │ │ x64, x86, ARM64 MSIX   │ │ Fan-In ZIPs + lipo│
├───────────────────────────┤ ├─────────────────────────┤ └────────┬──────────┘
│ 3c. WiX Toolset v5 MSI    │ │ (Release Builds Only)   │          │
│ x64, x86, ARM64 MSI       │ │                         │          │
└──────────────┬────────────┘ └────────┬────────────────┘          │
               │                       │                           │
               └───────────────────────┼───────────────────────────┘
                                       ▼
┌─────────────────────────────────────────────────────────────────────────────┐
│ 5. Cleanup Intermediate Artifacts (Deletes raw-*, slice-*, common-assets-*) │
└─────────────────────────────────────────────────────────────────────────────┘
```

### Invariant Rules (Must NEVER Be Violated):
1. **Zero Path Arithmetic:** Scripts must never crawl parent directories with relative paths like `../../..`. All scripts use `$env:GITHUB_WORKSPACE`, `$env:SCRIPTS_DIR`, or `$env:COMMON_SCRIPTS_DIR`.
2. **Strict Fail-Fast:** Always enforce `set -euo pipefail` (Bash), `$ErrorActionPreference = 'Stop'` (PowerShell), and explicit `if errorlevel 1 exit /b %errorlevel%` (CMD).
3. **Zero Fallback Policy for Binaries:** If an ARM64X merge or link step fails, **never** silently fall back to `Copy-Item` of a single slice. The build must abort immediately.
4. **Symlink Safety in ZIPs:** Never allow physical or unresolved symlinks in `.zip` archives. Version-aliased symlinks (`libcrypto.so -> libcrypto.so.3`) inflate archives on Windows extraction. Symlinks are stripped and restored via `install_symlinks.sh` on POSIX.
5. **No Debug Symbols in Release Archives:** Strip all Unix binaries (`strip -x` / `strip -S`). Never ship `.pdb` or `.dSYM` files in public archives.
6. **Stick to `ubuntu-24.04`:** Keep Linux runners explicitly pinned to `ubuntu-24.04` to avoid breaking changes in cross-compilation packages and `libsctp-dev`.

---

## 4. Windows ARM64X Dual-Architecture Deep-Dive

Windows on ARM (Surface Pro 11, Snapdragon X Elite, Qualcomm dev kits) supports ARM64X: a single PE binary containing both **Native ARM64 (AA64)** code and **ARM64EC (Emulation Compatible)** code.

### The ARM64X Dual-Slice Pipeline:
1. **Compilation (`compile-windows-arm64x-slices`):**
   * **Slice A (Native ARM64):** Target `VC-WIN64-ARM-SHARED` and `STATIC`, `vcvars: amd64_arm64`, configured with `multilib => "-arm64"`.
   * **Slice B (ARM64EC):** Target `VC-ARM64EC-SHARED` and `STATIC`, `vcvars: amd64_arm64`, configured with `multilib => "-arm64"`, `/arm64EC`, and `/MACHINE:ARM64EC`.
2. **Merging Static Libraries (`scripts/04_merge_arm64x/01_fuse_binaries.ps1`):**
   * Uses `lib.exe /NOLOGO /MACHINE:ARM64X /OUT:<merged.lib> <native.lib> <arm64ec.lib>`.
   * Merges `libcrypto.lib`, `libssl.lib`, and `liblegacy.lib`.
   * Dedicated single-architecture slices are also archived under `lib/static/arm64/` and `lib/static/arm64ec/`.
3. **Linking Dual-Mode DLLs:**
   * Both `/DEF:` (for ARM64EC) and **`/DEFARM64NATIVE:`** (for Native ARM64) must be passed to `link.exe /MACHINE:ARM64X`.
   * **Solving `WPACKET_*` LNK2001 Errors:** In OpenSSL, `WPACKET` functions are internal routines in `libcrypto` that are not exported in `libcrypto.def`. When linking `libssl-3-arm64.dll`, you must feed both the import library (`import\libcrypto.lib`) and the static crypto libraries (`arm64Static\libcrypto.lib` + `arm64ecStatic\libcrypto.lib`).
4. **Linking Dynamic Modules (Providers & Engines):**
   * **Providers (`legacy.dll`):** Must be linked strictly with `legacyprov.obj`, `arm64x_liblegacy.lib`, `arm64x_libcommon.lib`, and `libcrypto.lib`. **Never use wildcard object files (`*.obj`)**, which would pull in `libdefault` or base provider objects and trigger `LNK2005` multiple definition errors.
   * **Engines (`capi.dll`, `padlock.dll`, `loader_attic.dll`):** Linked with engine-specific `.obj` files and `libcrypto.lib`.
5. **The CLI Executable (`openssl.exe`):**
   * Staged strictly from the Native ARM64 slice. It must be **Pure Native AA64 (ARM64)**, not ARM64EC or ARM64X.
6. **Deep Verification (`scripts/04_merge_arm64x/02_verify_arm64x.ps1`):**
   * Runs `dumpbin /headers openssl.exe` $\rightarrow$ verifies `AA64 machine (ARM64)`.
   * Runs `dumpbin /headers <dll>` and `dumpbin /loadconfig <dll>` on every DLL $\rightarrow$ verifies `AA64 machine` header AND the presence of the **Dynamic Value Relocation Table (DVRT)**.

---

## 5. Windows HybridCRT & Parallel Compilation Engine

### HybridCRT (`config/99-win-hybridcrt.conf`)
By default, MSVC links the VC runtime dynamically (`vcruntime140.dll`), forcing end users to install Microsoft Visual C++ Redistributable packages.
* **HybridCRT Solution:**
  * **Compiler Flags (`cflags`):** Injects `/MT` (statically links standard C/C++ runtime and MSVC helper code).
  * **Linker Flags (`lflags`):** Passes `/NODEFAULTLIB:libucrt.lib /DEFAULTLIB:ucrt.lib` (dynamically links against Windows' built-in Universal CRT `ucrtbase.dll`, which is present on every Windows 10/11 system).
  * **Result:** Binaries have zero `vcruntime140.dll` dependencies while remaining fully lightweight.

### Parallel Builds via JOM and `/Z7`
* **The PDB Lock Contention Problem:** OpenSSL's default Windows build uses `/Zi`, which writes debug records into a single shared `.pdb` file. When building multi-threaded with `jom`, parallel processes collide on the PDB lock and crash.
* **The `/Z7` Solution:** Custom configurations strip `/Zi` and `/Fd` flags and inject `/Z7`, storing debug symbols directly within `.obj` files.
* **JOM Execution:** Compiles across all available CPU cores: `jom -j "%NUMBER_OF_PROCESSORS%"`. Cuts compilation time from ~15 minutes down to ~5 minutes per target.
* **Static Build Legacy PDB Hack:** In OpenSSL 3.0.x-3.3.x, `windows-makefile.tmpl` has a hardcoded install rule calling `copy.pl ossl_static.pdb`. When compiling with `/Z7`, no `.pdb` is generated. `03_compile_windows.cmd` writes a dummy file (`if not exist ossl_static.pdb echo dummy > ossl_static.pdb`) to satisfy the installer rule without crashing.

---

## 6. Windows Installers Architecture (InnoSetup, MSIX, WiX v5)

Installers are built exclusively for official release builds (`build_type == 'release'`).

### A. InnoSetup Multi-Architecture Setup (`.exe`)
* **File Name:** `openssl-<version>-Windows-installer.exe`
* **Template:** `config/openssl-installer.iss.template`
* **Multi-Arch Directory Staging:**
  * Native 64-bit binaries (x64 on x64, ARM64 on ARM64) $\rightarrow$ `bin64`.
  * Native 32-bit binaries $\rightarrow$ `bin32`.
  * Optional checkbox: `[x] 32-bit (x86) Compatibility Runtime` installs 32-bit libraries into `bin32` on 64-bit Windows.
* **Privileges Configuration:** `PrivilegesRequired=lowest`, `PrivilegesRequiredOverridesAllowed=dialog commandline`, `UsePreviousPrivileges=no`. This ensures the "All Users vs Current User" selection dialog always appears.
* **Upgrade Tracking:** Deterministic RFC 4122 UUIDv5 `AppId` generated from `taurustls.openssl.inno.<Major.Minor>`, allowing co-existence of different minor series (e.g. 3.0 and 3.4) while seamlessly upgrading patch releases (e.g. 3.4.0 $\rightarrow$ 3.4.1).

### B. MSIX Framework Packages (`.msix`)
* **File Names:** `openssl-<version>-Windows-x64.msix`, `openssl-<version>-Windows-x86.msix`, `openssl-<version>-Windows-arm64.msix`
* **Template:** `config/AppxManifest.xml.template`
* **Framework Declaration:** Declared strictly with `<Framework>true</Framework>`. Framework packages **cannot contain `<Applications>` or `<Capabilities>` elements** (violating this causes `MakeAppx` error `0x80080204`).
* **Standalone Architecture Distribution:** Microsoft Store / AppX specifications forbid framework packages inside an `.msixbundle`. Therefore, packages are published as 3 separate architecture files.
* **Publisher DN Requirement:** The `Publisher` attribute in `AppxManifest.xml` must match the Subject DN on the Azure code signing certificate character-for-character.

### C. WiX Toolset v5 MSI Installers (`.msi`)
* **File Names:** `openssl-<version>-Windows-x64.msi`, `openssl-<version>-Windows-x86.msi`, `openssl-<version>-Windows-arm64.msi`
* **Template:** `config/openssl.wxs.template`
* **Feature Tree UI (`WixUI_FeatureTree`):**
  * `OpenSSL Native Runtime`: Core files. Directory configurable via `ConfigurableDirectory="INSTALLFOLDER"`.
  * `Add native directory to PATH`: Toggleable sub-feature.
  * `32-bit (x86) Compatibility Runtime`: Toggleable sub-feature on x64 MSI. Configurable via `ConfigurableDirectory="INSTALLFOLDER32"`.
* **License Formatting:** Displays `LICENSE.rtf` with Segoe UI font and formatted paragraphs (generated by `scripts/01_build_common_assets/02_generate_license_rtf.ps1`).
* **Upgrade Tracking:** Deterministic GUIDs for `UpgradeCode` generated per `(Major.Minor, Architecture)`.

---

## 7. Cross-Platform & Mobile Pipelines (macOS, Linux, Android, iOS)

### macOS Universal Mach-O Fat Binaries
* **Runners:** Compilation runs on `macos-15` (Apple Silicon, Xcode 16) to preserve Delphi `minos` targets; `macOS universal` packaging (`lipo`/`install_name_tool`) runs on `macos-26`, and iOS packaging runs on `ubuntu-24.04` to reduce `macos-15` runner contention.
* **Slices & Delphi Linker `minos` Compatibility:** Compiles `darwin64-x86_64-cc` (`minos: 10.14`) and `darwin64-arm64-cc` (`minos: 11.0`). Explicit `-mmacosx-version-min` flags are mandatory because Delphi 13 emits 900+ linker hints on `libcrypto.a`/`libssl.a` if `minos` exceeds `10.14` (`OSX64`) or `11.0` (`OSXARM64`).
* **Relocatability (`install_name_tool`):**
  * Rewrites `LC_ID_DYLIB` to `@rpath/libname.dylib`.
  * Rewrites dependencies to `@loader_path/` (and `@loader_path/../` for modules).
  * Adds `@executable_path` and `@loader_path` to `LC_RPATH`.
* **Universal Fusion (`lipo`):** Uses `lipo -create` on executables, shared `.dylib`s, dynamic modules, and static `.a` archives.

### Linux (x64, arm64)
* **Runner:** `ubuntu-24.04`.
* **Dependencies:** `libsctp-dev` installed for SCTP protocol support.
* **Cross-Compilation (arm64):** Cross-compiled using `gcc-aarch64-linux-gnu` and `libc6-dev-arm64-cross`.
* **Relocatability:** Sets `-Wl,-rpath,'$ORIGIN'` during configuration.

### Android (arm64, arm)
* **NDK API Level:** API 21 (`android-arm64` and `android-arm`).
* **16KB Page Alignment:** Injects `-Wl,-z,max-page-size=16384` and `-fPIC` into `Configurations/15-android.conf` to satisfy Google Play Android 15 memory requirements.

### iOS (arm64 Device & sim-arm64 Apple Silicon Simulator)
* **Linkage:** True static archives only (`.a`).
* **Dynamic SDK Discovery:** `CROSS_TOP` and `CROSS_SDK` dynamically resolved via `xcrun --sdk iphoneos` and `xcrun --sdk iphonesimulator`.
* **Simulator Constraint:** Apple Silicon Simulator (`iossimulator-xcrun`) requires `minos: 14.0` under Xcode 15+.

---

## 8. Code Signing (Azure Trusted Signing) & Security Model

All Windows executables (`.exe`), dynamic libraries (`.dll`), dynamic modules (`providers\*.dll`, `engines\*.dll`), and installer outputs (`.exe`, `.msix`, `.msi`) are digitally signed using **Microsoft Azure Trusted Signing** via `azure/artifact-signing-action@v2`.

### Authentication & Secrets
* Authenticates via Service Principal using `azure/login@v3`:
  * `AZURE_CLIENT_ID`
  * `AZURE_CLIENT_SECRET`
  * `AZURE_SUBSCRIPTION_ID`
  * `AZURE_TENANT_ID`
* Signing configuration:
  * `AZURE_SIGNING_ACCOUNT_NAME`
  * `AZURE_CERTIFICATE_PROFILE_NAME`
  * `AZURE_MSIX_PUBLISHER` (exact Subject DN for AppX manifests)
  * `AZURE_CODESIGNING_ENDPOINT` (defaults to `https://eus.codesigning.azure.net/`)
  * RFC 3161 Timestamping: `http://timestamp.acs.microsoft.com`

### RBAC Permissions Required on Azure:
1. **Subscription / Resource Group Scope:** `Reader` role assigned to the App Registration.
2. **Certificate Profile Scope:** `Artifact Signing Certificate Profile Signer` role assigned to the App Registration.
3. *Note on Azure Replication:* Azure RBAC changes take **15 to 30 minutes** to replicate globally across signing endpoints.

---

## 9. Release Automation, Metadata Handoff & Upstream Tracking

### Universal Build Metadata Handoff
* In older pipelines, `build-metadata` (`version.txt`) was uploaded during `package-release (Linux x64)`. If Linux was excluded from the matrix, release publishing crashed.
* **Modern Fix:** Stage 0 (`validate-version`) unconditionally generates `version.txt` and uploads `build-metadata` artifact. This guarantees that partial or single-platform builds (e.g. Windows only) can be published safely.

### Chained Workflow Automation
1. **Upstream Daily Poller (`check-upstream.yml`):**
   * Scheduled daily at `00:00 UTC`.
   * Queries OpenSSL's official `release-metadata/data.json` to find all active, non-EOL cycles (3.0, 3.4, 4.0, etc.).
   * Compares upstream tags against our existing GitHub releases.
   * If a new release is detected, dispatches `build-openssl-release.yml` using a Personal Access Token (`RBPW_PAT`).
   * **Why PAT is Mandatory:** Using the default `GITHUB_TOKEN` to trigger a workflow triggers GitHub Actions anti-recursion protection, which silently blocks downstream chained workflows (`publish-release.yml`) from executing.
2. **Preset Release Kick-Start (`build-openssl-release.yml`):**
   * Takes a single parameter: `version` (e.g. `3.4.0`).
   * Enforces strict 3-digit numeric SemVer (`^[0-9]+\.[0-9]+\.[0-9]+$`).
   * Forwards execution to `build-openssl.yml` with all platforms, code signing, and installers enabled.
3. **Release Publisher (`publish-release.yml`):**
   * Triggers automatically when `Build OpenSSL` or `Build OpenSSL Release` completes on `main`.
   * Creates a GitHub Release in **Draft** status.
   * Uploads all `.zip`, `.exe`, `.msix`, and `.msi` assets with `--clobber`.
   * Automatically opens a GitHub Issue notifying maintainers to review and publish the release.

---

## 10. Repository Directory & Script Inventory

```text
OpenSSL-Distribution/
├── .github/workflows/
│   ├── build-openssl.yml              # Core orchestrator with granular boolean UI toggles
│   ├── build-openssl-release.yml      # Preset release kick-starter (strict SemVer validation)
│   ├── check-upstream.yml             # Daily cron polling OpenSSL data.json & triggering releases
│   └── publish-release.yml            # Downstream publisher creating draft GitHub releases
│
├── config/
│   ├── 99-win-hybridcrt.conf          # HybridCRT & ARM64X target configurations for MSVC
│   ├── AppxManifest.xml.template      # MSIX Framework package manifest template
│   ├── openssl-installer.iss.template # InnoSetup Pascal script template
│   ├── openssl.wxs.template           # WiX Toolset v5 XML installer template
│   ├── README.txt                     # Plain-text distribution README
│   ├── install_symlinks_linux.sh.template
│   └── install_symlinks_macos.sh.template
│
├── assets/
│   ├── app.ico                        # Multi-resolution Windows application icon
│   ├── WizardSmallImage.bmp           # InnoSetup 55x55 24-bit header bitmap
│   ├── openssl-150x150.png            # MSIX logo
│   ├── openssl-50x50.png              # MSIX logo
│   └── openssl-44x44.png              # MSIX logo
│
├── scripts/
│   ├── 00_validate_version/
│   │   └── 01_check_eol.sh            # EOL check, SHA resolution, dynamic matrix JSON generation
│   ├── 01_build_common_assets/
│   │   ├── 01_build_assets.sh         # Builds C headers (include/), HTML docs, README.txt
│   │   └── 02_generate_license_rtf.ps1# Generates formatted Segoe UI LICENSE.rtf for WiX MSI
│   ├── 02_compile_binaries/
│   │   ├── 01_validate_secrets.ps1    # Pre-flight check for Azure signing secrets
│   │   ├── 02_prepare_win_targets.sh  # Injects 99-win-hybridcrt.conf and checks no-docs
│   │   ├── 03_compile_windows.cmd     # Invokes jom /Z7 parallel MSVC build for x64/x86
│   │   ├── 04_check_binaries.ps1      # Discovers DLLs/EXEs for Azure signing
│   │   ├── 05_verify_signatures.ps1   # Validates Authenticode signatures on compiled binaries
│   │   ├── 06_install_linux_deps.sh   # Installs libsctp-dev and gcc-aarch64 cross-toolchains
│   │   ├── 07_compile_posix.sh        # Compiles Linux, macOS, Android, and iOS targets
│   │   └── 08_organize_posix.sh       # Strips symbols, organizes libs, creates install_symlinks.sh
│   ├── 03_compile_arm64x_slices/
│   │   ├── 01_prepare_slice_targets.sh# Injects HybridCRT config for ARM64/ARM64EC
│   │   └── 02_compile_slice.cmd       # Compiles Native ARM64 or ARM64EC slice with jom
│   ├── 04_merge_arm64x/
│   │   ├── 01_fuse_binaries.ps1       # Fuses static libs, links ARM64X DLLs & dynamic modules
│   │   ├── 02_verify_arm64x.ps1       # Deep dumpbin verification of AA64 and DVRT table
│   │   ├── 03_check_binaries.ps1      # Discovers fused binaries for Azure signing
│   │   └── 04_verify_signatures.ps1   # Validates Authenticode signatures on ARM64X DLLs
│   ├── 05_innosetup_installer/
│   │   ├── 01_validate_secrets.ps1    # Azure credentials check
│   │   ├── 02_stage_redist.ps1        # Stages multi-arch redistributables into redist/
│   │   ├── 03_build_installer.ps1     # Populates .iss template and runs ISCC compiler
│   │   └── 04_verify_signatures.ps1   # Validates Authenticode signature on installer .exe
│   ├── 06_msix_installers/
│   │   ├── 01_validate_secrets.ps1    # Azure credentials check
│   │   ├── 02_build_package.ps1       # Generates AppxManifest and runs MakeAppx per architecture
│   │   └── 03_verify_signatures.ps1   # Validates MSIX Authenticode signatures
│   ├── 07_wix_installers/
│   │   ├── 01_validate_secrets.ps1    # Azure credentials check
│   │   ├── 02_stage_redist.ps1        # Stages multi-arch redistributables and LICENSE.rtf
│   │   ├── 03_build_msi.ps1           # Populates openssl.wxs and compiles MSI via WiX v5
│   │   └── 04_verify_signatures.ps1   # Validates MSI Authenticode signatures
│   ├── 08_package_release/
│   │   ├── 01_merge_binaries.sh       # Merges raw binary artifacts into dist/
│   │   ├── 02_build_macos_universal.sh# Rewrites Mach-O headers and fuses slices via lipo
│   │   └── 03_finalize_package.sh     # Bundles common assets, adds version stamp, creates .zip
│   ├── 09_cleanup_artifacts/
│   │   └── 01_delete_artifacts.sh     # Deletes intermediate raw-*, slice-*, common-assets-*
│   ├── common/
│   │   ├── check_binaries.ps1         # Reusable binary discovery
│   │   ├── stage_windows_redist.ps1   # Reusable multi-arch redistributable staging
│   │   ├── validate_azure_secrets.ps1 # Reusable Azure credentials validation
│   │   ├── verify_signatures.ps1      # Reusable Authenticode signature verification
│   │   ├── init_posix_env.sh          # Common POSIX environment initialization
│   │   ├── init_windows_env.ps1       # Common Windows environment initialization
│   │   └── init_workspace.ps1         # Directory structure bootstrapping
│   └── local/
│       └── run_local.ps1              # Local Workflow Runner Emulator
│
├── doc/
│   ├── MAINTAINING.md                 # Full maintainer guide & CI/CD architecture documentation
│   ├── Refactoring_Plan.md            # Master refactoring checklist and progress tracking
│   └── PROJECT_STATUS_SNAPSHOT.md     # THIS FILE (Comprehensive context recovery snapshot)
│
└── local/                             # Local test fixtures and cached staging directories
    ├── InnoSetup/                     # Local InnoSetup test scripts
    └── redist/                        # Pre-staged multi-arch binaries (x64, x86, arm64)
```

---

## 11. Local Execution Engine (`run_local.ps1` & Incus in WSL2)

To debug and iterate on scripts locally without incurring GitHub Actions runner queue times:

### A. Local Runner Emulator (`scripts/local/run_local.ps1`)
The script initializes a `.runner/` state directory, setting `$env:GITHUB_OUTPUT` and `$env:GITHUB_ENV` to local text files, and exports all directory contract variables.

```powershell
# 1. Test an individual script:
.\scripts\local\run_local.ps1 -Script "scripts/01_build_common_assets/02_generate_license_rtf.ps1"

# 2. Test an entire job directory:
.\scripts\local\run_local.ps1 -Job "04_merge_arm64x"

# 3. Test compilation for a specific target:
.\scripts\local\run_local.ps1 -Job "02_compile_binaries" -Platform "Windows" -Arch "x64" -Linkage "shared"
```

### B. Linux Builds via Incus Containers in WSL2
To compile Linux, Android, or POSIX targets on Windows without installing cross-compilers on the Windows host:
```bash
# Inside WSL2:
incus launch images:ubuntu/24.04 openssl-builder
incus exec openssl-builder -- apt-get update
incus exec openssl-builder -- apt-get install -y build-essential libsctp-dev gcc-aarch64-linux-gnu libc6-dev-arm64-cross perl jq

# Mount workspace into container:
incus config device add openssl-builder workspace disk source=/mnt/z/Projects/Embarcadero/Delphi/GitHub/TaurusTLS-Developers/OpenSSL-Distribution path=/workspace

# Execute build step inside container:
incus exec openssl-builder -- /workspace/scripts/02_compile_binaries/07_compile_posix.sh
```

---

## 12. Tribal Knowledge, Edge Cases & Troubleshooting Matrix

| Issue / Symptom | Root Cause | Exact Solution |
| :--- | :--- | :--- |
| **`disables unknown feature docs` on OpenSSL 3.0 / 3.1** | The `no-docs` flag was added in OpenSSL 3.2.0. Passing it to older releases causes configuration failure. | `02_prepare_win_targets.sh` and `01_prepare_slice_targets.sh` grep `INSTALL.md` for `no-docs`. If absent, `"__DOCS__"` is stripped from `99-win-hybridcrt.conf`. |
| **`Can't Open ossl_static.pdb` during static Windows build** | Multi-threaded `/Z7` compilation skips `.pdb` generation, but legacy `windows-makefile.tmpl` calls `copy.pl ossl_static.pdb`. | `03_compile_windows.cmd` writes a dummy `ossl_static.pdb` file before executing `nmake install_sw`. |
| **`WPACKET_*` LNK2001 unresolved symbol in ARM64X `libssl`** | Helper routines are private functions inside `libcrypto` not exposed in the `.def` export table. | Pass static `libcrypto.lib` archives alongside the import library to `link.exe` when linking `libssl`. |
| **`LNK2005: already defined in libdefault` when linking `legacy.dll`** | Passing wildcard `*.obj` mixes object files from `libdefault` with `liblegacy`. | Selectively link only `legacyprov.obj`, `arm64x_liblegacy.lib`, `arm64x_libcommon.lib`, and `libcrypto.lib`. |
| **MakeAppx `0x80080204` validation failure** | Framework packages (`<Framework>true</Framework>`) forbid `<Applications>` and `<Capabilities>` elements. | Exclude both tags from `config/AppxManifest.xml.template` and ensure Publisher DN matches Azure certificate exactly. |
| **Azure Signing `403 Forbidden`** | Missing `Artifact Signing Certificate Profile Signer` role, or RBAC has not finished replicating. | Assign role on Certificate Profile scope and allow 15–30 minutes for Microsoft Entra replication. |
| **Downstream `publish-release.yml` not triggering** | Default `GITHUB_TOKEN` triggered upstream workflow, invoking GitHub Actions anti-loop guard. | Dispatch upstream workflows using Personal Access Token (`RBPW_PAT`). |
| **Duplicate file inflation in Windows ZIP extraction** | Archiving unversioned POSIX symlinks (`libcrypto.so`) creates physical copies on Windows unzip. | Explicitly exclude version aliases from ZIP archives (`! -name "*.so"` unversioned) and supply `install_symlinks.sh`. |

---

## 13. Next Action Items & Pending Roadmap

1. **Phase 3 Local Runner Finalization:**
   * Finalize the integration of `incus` container commands directly into `scripts/local/run_local.ps1` to allow one-click execution of Linux jobs from PowerShell.
   * Finalize mock artifact handoff logic in `run_local.ps1` so developers can stage mock artifacts into `slices/` or `raw_binaries/` and test downstream installer jobs offline.
2. **Phase 4 & Release Chaining Verification:**
   * Perform an end-to-end dry-run of `build-openssl-release.yml` for an active OpenSSL version (e.g. `3.4.1`) on a development branch.
   * Verify that `publish-release.yml` correctly receives universal `build-metadata` and uploads all 4 distribution formats.
3. **Phase 5 Documentation & Polish:**
   * Update the root `README.md` to reflect the new dynamic UI options and the 4 distribution formats.
   * Clean up temporary restructuring scripts (`restructure_script.sh`, `commit-restructure.sh`) once verified.

