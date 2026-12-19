#include <fstream>
#include <iostream>
#include <regex>
#include <spirv_glsl.hpp>

using namespace spirv_cross;

class GeometryCompiler : public CompilerGLSL {
  public:
    using CompilerGLSL::CompilerGLSL;

    std::pair<uint32_t, uint32_t> lower(std::ostream &output) {
        auto modes = get_execution_mode_bitset();
        auto limit = get_execution_mode_argument(spv::ExecutionModeOutputVertices);
        unsigned width = modes.get(spv::ExecutionModeInputPoints) ? 1
                         : modes.get(spv::ExecutionModeTriangles) ? 3
                                                                  : 0;
        if (get_execution_model() != spv::ExecutionModelGeometry || !width ||
            !modes.get(spv::ExecutionModeOutputTriangleStrip) ||
            get_execution_mode_argument(spv::ExecutionModeInvocations) > 1 || limit < 3 || limit > 256)
            throw std::runtime_error("expected points or triangles to triangle_strip with 3..256 vertices");

        update_active_builtins();
        for (auto id : get_active_interface_variables()) {
            auto storage = get_storage_class(id);
            if ((storage != spv::StorageClassInput && storage != spv::StorageClassOutput) ||
                has_decoration(id, spv::DecorationLocation))
                throw std::runtime_error("only built-in position inputs and outputs are supported");
        }
        if (!get_specialization_constants().empty())
            throw std::runtime_error("specialization constants are unsupported");

        auto options = get_common_options();
        options.vulkan_semantics = true;
        set_common_options(options);
        auto body = compile();
        for (std::sregex_iterator i(body.begin(), body.end(), builtin), end; i != end; ++i)
            if (i->str() != "gl_in" && i->str() != "gl_Position" && i->str() != "gl_PrimitiveIDIn")
                throw std::runtime_error("unsupported built-in " + i->str());

        body =
            std::regex_replace(body, std::regex(R"(\bgl_PrimitiveIDIn\b)"), "int(gl_GlobalInvocationID.x)");
        auto stride = 3 * (limit - 2);
        output << "#version 450\nconst uint mvkGS_width = " << width
               << "u;\nconst uint mvkGS_stride = " << stride << "u;\n";
        output << R"(
layout(local_size_x = 1) in;
layout(std430, binding = 0) readonly buffer mvkGS_InputPositions { vec4 mvkGS_positions[]; };
layout(std430, binding = 1) writeonly buffer mvkGS_Triangles { vec4 mvkGS_vertices[]; };
struct mvkGS_Point { vec4 mvkGS_position; };
mvkGS_Point mvkGS_incoming[mvkGS_width];
vec4 mvkGS_position, mvkGS_previous, mvkGS_older;
uint mvkGS_stripLength, mvkGS_cursor, mvkGS_stop;

void mvkGS_emitPosition() {
    if (mvkGS_stripLength >= 2 && mvkGS_cursor + 3 <= mvkGS_stop) {
        bool odd = (mvkGS_stripLength & 1u) != 0;
        mvkGS_vertices[mvkGS_cursor++] = odd ? mvkGS_previous : mvkGS_older;
        mvkGS_vertices[mvkGS_cursor++] = odd ? mvkGS_older : mvkGS_previous;
        mvkGS_vertices[mvkGS_cursor++] = mvkGS_position;
    }
    mvkGS_older = mvkGS_previous;
    mvkGS_previous = mvkGS_position;
    ++mvkGS_stripLength;
}
#define main mvkGS_runGeometry
)";
        output << std::regex_replace(std::regex_replace(body, std::regex(R"(\bgl_in\b)"), "mvkGS_incoming"),
                                     std::regex(R"(\bgl_Position\b)"), "mvkGS_position");
        output << R"(
#undef main
void main() {
    uint index = gl_GlobalInvocationID.x;
    for (uint i = 0; i < mvkGS_width; ++i) mvkGS_incoming[i].mvkGS_position = mvkGS_positions[index * mvkGS_width + i];
    mvkGS_cursor = index * mvkGS_stride;
    mvkGS_stop = mvkGS_cursor + mvkGS_stride;
    mvkGS_stripLength = 0;
    mvkGS_previous = mvkGS_older = vec4(0);
    mvkGS_runGeometry();
    while (mvkGS_cursor < mvkGS_stop) mvkGS_vertices[mvkGS_cursor++] = vec4(0, 0, 0, 1);
}
)";
        return {width, stride};
    }

  private:
    const std::regex builtin{R"(\bgl_\w+)"};
    void emit_header() override {}
    void emit_instruction(const Instruction &inst) override {
        switch (inst.op) {
        case spv::OpEmitVertex:
            statement("mvkGS_emitPosition();");
            break;
        case spv::OpEndPrimitive:
            statement("mvkGS_stripLength = 0;");
            break;
        case spv::OpEmitStreamVertex:
        case spv::OpEndStreamPrimitive:
            throw std::runtime_error("multiple streams unsupported");
        default:
            CompilerGLSL::emit_instruction(inst);
        }
    }
};

int main(int argc, char **argv) try {
    if (argc != 2)
        throw std::runtime_error("usage: lower geometry.spv");
    std::ifstream file(argv[1], std::ios::binary | std::ios::ate);
    auto size = file.tellg();
    if (size < 20 || size > 1024 * 1024 || size % 4)
        throw std::runtime_error("invalid module size");
    std::vector<uint32_t> words(size / 4);
    file.seekg(0);
    if (!file.read(reinterpret_cast<char *>(words.data()), size))
        throw std::runtime_error("read failed");
    GeometryCompiler compiler(std::move(words));
    std::ofstream output("lowered.comp");
    output.exceptions(std::ios::failbit | std::ios::badbit);
    auto [width, stride] = compiler.lower(output);
    output.close();
    std::cout << width << ' ' << stride << '\n';
} catch (const std::exception &e) {
    std::cerr << e.what() << '\n';
    return 1;
}
