# Third-party components

| Folder | Component | License |
|---|---|---|
| `system\fidelityfx\` | AMD FidelityFX SDK runtime DLLs (loader 2.3.0, upscaler 4.1.2, frame generation 4.0.2). They are **not** in the git repository; they ship in the GitHub Release zip. | AMD binary redistribution license, © Advanced Micro Devices, Inc. Binary-only redistribution with the notice kept; no reverse engineering. Full text: `system\fidelityfx\LICENSE-AMD-FidelityFX-SDK.md`. Source of the SDK: https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK |
| `system\BigC-Engine.exe` | Built from `../engine-source` (VIctory, eikkapine/victory-amd + the Big C patches). Not in the git repository; it ships in the GitHub Release. | GPL-3.0-or-later (see `../LICENSE`) |
| `system\D3D12\` (optional, Windows 10 only) | Microsoft DirectX 12 Agility SDK runtime (`D3D12Core.dll`), fetched by `cargo xtask agility` | Microsoft DirectX 12 Agility SDK license — https://devblogs.microsoft.com/directx/directx12agility/ |

The Rust crates the engine is built from keep their own licenses (MIT / Apache-2.0 and others).
See `../engine-source/Cargo.lock`.
