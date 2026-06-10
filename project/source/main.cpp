#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <fcntl.h>

#include <string_view>
#include <array>
#include <string>

#include <switch.h>
#include "deko3d.h"
#include "switch/runtime/hosversion.h"
#include "switch/sf/service.h"
#include "switch/services/async.h"
#include "switch/services/nifm.h"
#include "switch/services/ns.h"
#include "switch/services/spl.h"
#include "deko3d.hpp"

namespace sys {
struct state {
    PadState pad;
    dk::Device device;
    dk::MemBlock uniform_buf;
    dk::Queue queue;
    dk::CmdBuf dyn_cmdbuf;
    struct {
        dk::MemBlock code_mem;
        dk::Shader shader;
    } shaders[8];
};

dk::MemBlock load_shader_into_mem(sys::state& state, std::string_view fname, void** ctrlmem) {
    auto const s_fname = std::string{fname};
    FILE *fp = ::fopen(s_fname.c_str(), "rb");
    if (fp) {
        struct stat st;
        stat(s_fname.c_str(), std::addressof(st));
        auto const align = DK_SHADER_CODE_UNUSABLE_SIZE;
        auto const size = uint32_t(((st.st_size + align) / align) * align);
        auto code_mem = dk::MemBlockMaker{state.device, size}.setFlags(DkMemBlockFlags_Code).create();

        struct DkshHeader {
            uint32_t magic; // DKSH_MAGIC
            uint32_t header_sz; // sizeof(DkshHeader)
            uint32_t control_sz;
            uint32_t code_sz;
            uint32_t programs_off;
            uint32_t num_programs;
        } hdr;
        fread(std::addressof(hdr), sizeof(DkshHeader), 1, fp);

        *ctrlmem = malloc(hdr.control_sz);
        fread(*ctrlmem, hdr.control_sz, 1, fp);

        fread(code_mem.getCpuAddr(), size, 1, fp);
        fclose(fp);
        return code_mem;
    }
    return {};
}

void load_shader(sys::state& state, std::string_view fname, size_t index) {
    void *ctrlmem = nullptr;
    auto const code_mem = sys::load_shader_into_mem(state, fname, std::addressof(ctrlmem));
    dk::ShaderMaker{code_mem, 0}
        .setControl(ctrlmem)
        .setProgramId(0)
        .initialize(state.shaders[index].shader);
    state.shaders[index].code_mem = code_mem;
}

void init_graphics(sys::state& state) {
    state.device = dk::DeviceMaker{}.create();
    state.uniform_buf = dk::MemBlockMaker(state.device, 4096).create();

    sys::load_shader(state, "romfs:/shaders/screen_vsh.dksh", 0);

    state.queue = dk::QueueMaker{state.device}.create();

    state.dyn_cmdbuf.setStencil(DkFace_FrontAndBack, 0xFF, 0x0, 0xFF);
    auto depth_stencil_state = dk::DepthStencilState{}
        .setStencilTestEnable(true)
        .setStencilFrontCompareOp(DkCompareOp_Always)
        .setStencilFrontFailOp(DkStencilOp_Keep)
        .setStencilFrontDepthFailOp(DkStencilOp_Keep)
        .setStencilFrontPassOp(DkStencilOp_IncrWrap)
        .setStencilBackCompareOp(DkCompareOp_Always)
        .setStencilBackFailOp(DkStencilOp_Keep)
        .setStencilBackDepthFailOp(DkStencilOp_Keep)
        .setStencilBackPassOp(DkStencilOp_DecrWrap);
    state.dyn_cmdbuf.bindDepthStencilState(depth_stencil_state);

    state.dyn_cmdbuf = dk::CmdBufMaker{state.device}.create();
    state.dyn_cmdbuf.pushConstants(state.uniform_buf.getGpuAddr(), state.uniform_buf.getSize(), 0, state.uniform_buf.getSize(), nullptr);
    state.dyn_cmdbuf.bindUniformBuffer(DkStage_Fragment, 0, state.uniform_buf.getGpuAddr(), state.uniform_buf.getSize());

    state.dyn_cmdbuf.bindColorWriteState(dk::ColorWriteState{}.setMask(0, 0));
    state.dyn_cmdbuf.bindRasterizerState(dk::RasterizerState{}.setCullMode(DkFace_None));

    state.dyn_cmdbuf.draw(DkPrimitive_Triangles, 6, 1, 0, 0);
}

void swap_graphics(sys::state& state) {
    state.queue.submitCommands(state.dyn_cmdbuf.finishList());
    state.queue.waitIdle();
}

void finish_graphics(sys::state& state) {
    state.dyn_cmdbuf.destroy();
    state.uniform_buf.destroy();
    state.device.destroy();
}

}

int main(int argc, char* argv[]) {
    sys::state state;

    Result ret = 0;
    if (R_FAILED(ret = setsysInitialize()))
        printf("setsysInitialize() failed: 0x%x.\n\n", ret);
    if (R_FAILED(ret = splInitialize()))
        printf("splInitialize() failed: 0x%x.\n\n", ret);
    if (R_FAILED(ret = nsInitialize()))
        printf("nsInitialize() failed: 0x%x.\n\n", ret);

    padConfigureInput(1, HidNpadStyleSet_NpadStandard);

    padInitializeDefault(&state.pad);
    sys::init_graphics(state);
    printf("created device\n");

    while (appletMainLoop()) {
        padUpdate(&state.pad);
        u64 btn = padGetButtonsDown(&state.pad);
        if (btn & HidNpadButton_Plus)
            break;
        sys::swap_graphics(state);
    }
    sys::finish_graphics(state);   
    return 0;
}
