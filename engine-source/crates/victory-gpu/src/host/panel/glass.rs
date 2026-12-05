//! The `vice` panel as glass over the game (`VICTORY_PANEL_GLASS=1`; off by
//! default; A/B-able with `VICTORY_AB=<s>,VICTORY_PANEL_GLASS`): instead of
//! copying the box onto the swap chain's buffer, one draw blends the panel's
//! picture (premultiplied RGBA in a buffer of the card's) over it, so the
//! game shows through. A frame records two state changes of the buffer and
//! one triangle under a scissor the box's size: the picture is read as a
//! raw buffer through a root descriptor, so no descriptor heap is touched.
//! The pipeline is made once per swap-chain format; if it cannot be, the
//! panel is copied as before.

use std::sync::OnceLock;

use windows::Win32::Foundation::RECT;
use windows::Win32::Graphics::Direct3D::Fxc::D3DCompile;
use windows::Win32::Graphics::Direct3D::{D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST, ID3DBlob};
use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::Common::*;
use windows::core::{PCSTR, s};

use crate::host::{Host, transition};

/// Whether the glass is asked for now (`VICTORY_PANEL_GLASS=1`, or its
/// phase of `VICTORY_AB`). Read once a frame by the caller.
pub(super) fn wanted() -> bool {
    crate::ab::pick("VICTORY_PANEL_GLASS").unwrap_or_else(|| {
        static ON: OnceLock<bool> = OnceLock::new();
        *ON.get_or_init(|| std::env::var_os("VICTORY_PANEL_GLASS").is_some_and(|v| v == "1"))
    })
}

/// The constants: the box's place and size on the screen, its row pitch
/// in bytes, and bit 0 of the flags to square the colours (the linear
/// half-float swap chain, as `encode` does).
const SOURCE: &str = r#"
#define RS "RootConstants(num32BitConstants=8, b0), SRV(t0, visibility=SHADER_VISIBILITY_PIXEL)"
cbuffer Box : register(b0) { uint4 at; uint4 how; };
ByteAddressBuffer picture : register(t0);
[RootSignature(RS)]
float4 vs(uint id : SV_VertexID) : SV_Position {
    float2 corner = float2((id << 1) & 2, id & 2);
    return float4(corner * float2(2, -2) + float2(-1, 1), 0, 1);
}
[RootSignature(RS)]
float4 ps(float4 pos : SV_Position) : SV_Target {
    uint2 p = uint2(pos.xy);
    if (p.x < at.x || p.y < at.y) discard;
    p -= at.xy;
    if (p.x >= at.z || p.y >= at.w) discard;
    uint word = picture.Load(p.y * how.x + p.x * 4);
    float4 c = float4(word & 255, (word >> 8) & 255, (word >> 16) & 255, word >> 24) / 255.0;
    if (how.y & 1) c.rgb *= c.rgb;
    return c;
}
"#;

fn compile(entry: PCSTR, target: PCSTR) -> windows::core::Result<ID3DBlob> {
    let mut code: Option<ID3DBlob> = None;
    // SAFETY: the source and names live through the call; the out pointer
    // is ours.
    unsafe {
        D3DCompile(SOURCE.as_ptr().cast(), SOURCE.len(), s!("panel glass"), None, None, entry, target, 0, 0, &mut code, None)?;
    }
    code.ok_or_else(windows::core::Error::empty)
}

/// The draw's pipeline for one swap-chain format.
pub(super) struct Glass {
    pub(super) format: DXGI_FORMAT,
    root: ID3D12RootSignature,
    pso: ID3D12PipelineState,
}

// SAFETY: D3D12 objects are free-threaded.
unsafe impl Send for Glass {}

impl Glass {
    pub(super) fn new(host: &Host, format: DXGI_FORMAT) -> windows::core::Result<Glass> {
        let (vs, ps) = (compile(s!("vs"), s!("vs_5_1"))?, compile(s!("ps"), s!("ps_5_1"))?);
        // SAFETY: the blobs' own bytes, alive through the calls.
        unsafe {
            let bytes = |b: &ID3DBlob| std::slice::from_raw_parts(b.GetBufferPointer().cast::<u8>(), b.GetBufferSize());
            let code = |b: &ID3DBlob| D3D12_SHADER_BYTECODE { pShaderBytecode: b.GetBufferPointer(), BytecodeLength: b.GetBufferSize() };
            let root: ID3D12RootSignature = host.device.CreateRootSignature(0, bytes(&vs))?;
            let mut desc = D3D12_GRAPHICS_PIPELINE_STATE_DESC {
                pRootSignature: std::mem::transmute_copy(&root),
                VS: code(&vs),
                PS: code(&ps),
                SampleMask: u32::MAX,
                RasterizerState: D3D12_RASTERIZER_DESC {
                    FillMode: D3D12_FILL_MODE_SOLID,
                    CullMode: D3D12_CULL_MODE_NONE,
                    ..Default::default()
                },
                PrimitiveTopologyType: D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE,
                NumRenderTargets: 1,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                ..Default::default()
            };
            desc.RTVFormats[0] = format;
            // The picture is premultiplied: what it covers comes through
            // by one minus its opacity. The buffer's own alpha is left.
            desc.BlendState.RenderTarget[0] = D3D12_RENDER_TARGET_BLEND_DESC {
                BlendEnable: true.into(),
                LogicOpEnable: false.into(),
                SrcBlend: D3D12_BLEND_ONE,
                DestBlend: D3D12_BLEND_INV_SRC_ALPHA,
                BlendOp: D3D12_BLEND_OP_ADD,
                SrcBlendAlpha: D3D12_BLEND_ZERO,
                DestBlendAlpha: D3D12_BLEND_ONE,
                BlendOpAlpha: D3D12_BLEND_OP_ADD,
                LogicOp: D3D12_LOGIC_OP_NOOP,
                RenderTargetWriteMask: (D3D12_COLOR_WRITE_ENABLE_RED.0 | D3D12_COLOR_WRITE_ENABLE_GREEN.0 | D3D12_COLOR_WRITE_ENABLE_BLUE.0) as u8,
            };
            let pso = host.device.CreateGraphicsPipelineState(&desc)?;
            Ok(Glass { format, root, pso })
        }
    }

    /// Records the blend of `picture` (`size` pixels, rows `pitch` bytes
    /// apart, in the pixel shader's read state) onto `back` (a buffer of
    /// the swap chain, `screen` pixels, in the copy destination state,
    /// left in it) at `at`. False if no render target view was free: the
    /// caller then copies instead.
    #[allow(clippy::too_many_arguments)]
    pub(super) fn record(
        &self,
        host: &Host,
        list: &ID3D12GraphicsCommandList,
        back: &ID3D12Resource,
        picture: &ID3D12Resource,
        (screen_w, screen_h): (u32, u32),
        (x, y): (u32, u32),
        (w, h): (u32, u32),
        pitch: u32,
        linear: bool,
    ) -> bool {
        let Some(rtv) = host.rtv(Some(back), None) else { return false };
        let right = (x + w).min(screen_w);
        let bottom = (y + h).min(screen_h);
        if right <= x || bottom <= y {
            return true;
        }
        let constants: [u32; 8] = [x, y, w, h, pitch, u32::from(linear), 0, 0];
        // SAFETY: an open list and live resources; the view is held until
        // the draw is recorded.
        unsafe {
            list.ResourceBarrier(&[transition(back, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_RENDER_TARGET)]);
            list.OMSetRenderTargets(1, Some(&rtv.handle), false, None);
            list.SetGraphicsRootSignature(&self.root);
            list.SetPipelineState(&self.pso);
            list.SetGraphicsRoot32BitConstants(0, 8, constants.as_ptr().cast(), 0);
            list.SetGraphicsRootShaderResourceView(1, picture.GetGPUVirtualAddress());
            list.IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
            list.RSSetViewports(&[D3D12_VIEWPORT {
                Width: screen_w as f32,
                Height: screen_h as f32,
                MaxDepth: 1.0,
                ..Default::default()
            }]);
            list.RSSetScissorRects(&[RECT { left: x as i32, top: y as i32, right: right as i32, bottom: bottom as i32 }]);
            list.DrawInstanced(3, 1, 0, 0);
            list.ResourceBarrier(&[transition(back, D3D12_RESOURCE_STATE_RENDER_TARGET, D3D12_RESOURCE_STATE_COPY_DEST)]);
        }
        true
    }
}
