#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vulkan/vulkan.h>

#define CHECK(call)                                                                                          \
    do {                                                                                                     \
        VkResult r = (call);                                                                                 \
        if (r) {                                                                                             \
            fprintf(stderr, "%s: %d\n", #call, r);                                                           \
            exit(1);                                                                                         \
        }                                                                                                    \
    } while (0)
#define INFO(t) .sType = VK_STRUCTURE_TYPE_##t

enum { Side = 64, Bytes = Side * Side * 4 };
static VkDevice device;
static VkPhysicalDevice gpu;
static VkDeviceMemory allocate(VkMemoryRequirements req, VkMemoryPropertyFlags flags) {
    VkPhysicalDeviceMemoryProperties p;
    vkGetPhysicalDeviceMemoryProperties(gpu, &p);
    for (unsigned i = 0; i < p.memoryTypeCount; i++)
        if ((req.memoryTypeBits & (1u << i)) && (p.memoryTypes[i].propertyFlags & flags) == flags) {
            VkMemoryAllocateInfo a = {INFO(MEMORY_ALLOCATE_INFO), .allocationSize = req.size,
                                      .memoryTypeIndex = i};
            VkDeviceMemory mem;
            CHECK(vkAllocateMemory(device, &a, NULL, &mem));
            return mem;
        }
    exit(2);
}

typedef struct {
    VkBuffer handle;
    VkDeviceMemory memory;
    void *data;
} Buffer;
static Buffer buffer(unsigned size, VkBufferUsageFlags usage) {
    Buffer b = {0};
    VkBufferCreateInfo info = {INFO(BUFFER_CREATE_INFO), .size = size, .usage = usage};
    CHECK(vkCreateBuffer(device, &info, NULL, &b.handle));
    VkMemoryRequirements req;
    vkGetBufferMemoryRequirements(device, b.handle, &req);
    b.memory = allocate(req, VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT);
    CHECK(vkBindBufferMemory(device, b.handle, b.memory, 0));
    CHECK(vkMapMemory(device, b.memory, 0, size, 0, &b.data));
    return b;
}
static VkPipelineShaderStageCreateInfo stage(const char *path, VkShaderStageFlagBits type) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        perror(path);
        exit(1);
    }
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    rewind(f);
    uint32_t *words = malloc(n);
    if (!words || fread(words, 1, n, f) != (size_t)n)
        exit(1);
    fclose(f);
    VkShaderModuleCreateInfo m = {INFO(SHADER_MODULE_CREATE_INFO), .codeSize = n, .pCode = words};
    VkPipelineShaderStageCreateInfo s = {INFO(PIPELINE_SHADER_STAGE_CREATE_INFO), .stage = type,
                                         .pName = "main"};
    CHECK(vkCreateShaderModule(device, &m, NULL, &s.module));
    free(words);
    return s;
}

int main(int argc, char **argv) {
    if (argc != 4 && argc != 5)
        return 1;
    VkPolygonMode mode = VK_POLYGON_MODE_FILL;
    if (argc == 5) {
        if (!strcmp(argv[4], "line"))
            mode = VK_POLYGON_MODE_LINE;
        else if (!strcmp(argv[4], "point"))
            mode = VK_POLYGON_MODE_POINT;
        else
            return 1;
    }
    unsigned width = atoi(argv[2]);
    int stride = atoi(argv[3]);
    if ((width != 1 && width != 3) || stride < 0 || stride > 762)
        return 1;
    VkApplicationInfo app = {INFO(APPLICATION_INFO), .apiVersion = VK_API_VERSION_1_3};
    VkInstanceCreateInfo inst = {INFO(INSTANCE_CREATE_INFO), .pApplicationInfo = &app};
    VkInstance instance;
    CHECK(vkCreateInstance(&inst, NULL, &instance));
    uint32_t count = 1;
    CHECK(vkEnumeratePhysicalDevices(instance, &count, &gpu));
    if (!count)
        return 1;
    VkPhysicalDeviceProperties props;
    vkGetPhysicalDeviceProperties(gpu, &props);
    fprintf(stderr, "%s %s\n", props.deviceName, stride ? "compute" : "geometry");
    VkQueueFamilyProperties families[32];
    count = 32;
    vkGetPhysicalDeviceQueueFamilyProperties(gpu, &count, families);
    unsigned family = 0;
    while (family < count && (families[family].queueFlags & 3) != 3)
        family++;
    if (family == count)
        return 1;
    float priority = 1;
    VkDeviceQueueCreateInfo qi = {INFO(DEVICE_QUEUE_CREATE_INFO), .queueFamilyIndex = family, .queueCount = 1,
                                  .pQueuePriorities = &priority};
    VkPhysicalDeviceDynamicRenderingFeatures dyn = {INFO(PHYSICAL_DEVICE_DYNAMIC_RENDERING_FEATURES),
                                                    .dynamicRendering = 1};
    VkPhysicalDeviceFeatures features = {.geometryShader = !stride, .fillModeNonSolid = mode != VK_POLYGON_MODE_FILL};
    VkDeviceCreateInfo di = {INFO(DEVICE_CREATE_INFO), .pNext = &dyn, .queueCreateInfoCount = 1,
                             .pQueueCreateInfos = &qi, .pEnabledFeatures = &features};
    CHECK(vkCreateDevice(gpu, &di, NULL, &device));
    VkQueue queue;
    vkGetDeviceQueue(device, family, 0, &queue);
    VkCommandPoolCreateInfo pi = {INFO(COMMAND_POOL_CREATE_INFO), .queueFamilyIndex = family};
    VkCommandPool pool;
    CHECK(vkCreateCommandPool(device, &pi, NULL, &pool));
    VkCommandBufferAllocateInfo ca = {INFO(COMMAND_BUFFER_ALLOCATE_INFO), .commandPool = pool,
                                      .commandBufferCount = 1};
    VkCommandBuffer cmd;
    CHECK(vkAllocateCommandBuffers(device, &ca, &cmd));
    VkCommandBufferBeginInfo begin = {INFO(COMMAND_BUFFER_BEGIN_INFO)};
    CHECK(vkBeginCommandBuffer(cmd, &begin));

    const float points[][4] = {{-.875f, -.75f, .25f, 1}, {-.5f, 0, .75f, 1}, {.125f, .25f, .25f, 1}};
    const float triangles[][4] = {{-.875f, -.75f, .25f, 1}, {-.875f, -.5f, .25f, 1}, {-.375f, -.75f, .25f, 1},
                                  {-.5f, 0, .25f, 1},       {-.5f, .25f, .25f, 1},   {0, 0, .25f, 1},
                                  {.125f, .25f, .25f, 1},   {.125f, .5f, .25f, 1},   {.625f, .25f, .25f, 1}};
    const unsigned num = sizeof(points) / sizeof(points[0]);
    VkBufferUsageFlags flags = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT | VK_BUFFER_USAGE_VERTEX_BUFFER_BIT;
    Buffer input = buffer(width * sizeof(points), flags),
           output = buffer(sizeof(points) * (stride ? stride : 1), flags),
           pixels = buffer(Bytes, VK_BUFFER_USAGE_TRANSFER_DST_BIT);
    memcpy(input.data, width == 1 ? points : triangles, width * sizeof(points));
    VkDescriptorSetLayoutBinding bindings[2];
    for (int i = 0; i < 2; i++)
        bindings[i] = (VkDescriptorSetLayoutBinding){i, VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1,
                                                     VK_SHADER_STAGE_COMPUTE_BIT, NULL};
    VkDescriptorSetLayoutCreateInfo li = {INFO(DESCRIPTOR_SET_LAYOUT_CREATE_INFO), .bindingCount = 2,
                                          .pBindings = bindings};
    VkDescriptorSetLayout setLayout;
    CHECK(vkCreateDescriptorSetLayout(device, &li, NULL, &setLayout));
    VkPipelineLayoutCreateInfo pl = {INFO(PIPELINE_LAYOUT_CREATE_INFO), .setLayoutCount = 1,
                                     .pSetLayouts = &setLayout};
    VkPipelineLayout layout;
    CHECK(vkCreatePipelineLayout(device, &pl, NULL, &layout));
    VkDescriptorPool descriptorPool = 0;
    VkPipeline compute = 0;
    if (stride) {
        VkDescriptorPoolSize size = {VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 2};
        VkDescriptorPoolCreateInfo dpi = {INFO(DESCRIPTOR_POOL_CREATE_INFO), .maxSets = 1, .poolSizeCount = 1,
                                          .pPoolSizes = &size};
        CHECK(vkCreateDescriptorPool(device, &dpi, NULL, &descriptorPool));
        VkDescriptorSetAllocateInfo ai = {INFO(DESCRIPTOR_SET_ALLOCATE_INFO),
                                          .descriptorPool = descriptorPool, .descriptorSetCount = 1,
                                          .pSetLayouts = &setLayout};
        VkDescriptorSet set;
        CHECK(vkAllocateDescriptorSets(device, &ai, &set));
        for (int i = 0; i < 2; i++) {
            VkDescriptorBufferInfo bi = {i ? output.handle : input.handle, 0, VK_WHOLE_SIZE};
            VkWriteDescriptorSet write = {INFO(WRITE_DESCRIPTOR_SET),
                                          .dstSet = set,
                                          .dstBinding = i,
                                          .descriptorCount = 1,
                                          .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
                                          .pBufferInfo = &bi};
            vkUpdateDescriptorSets(device, 1, &write, 0, NULL);
        }
        VkComputePipelineCreateInfo ci = {INFO(COMPUTE_PIPELINE_CREATE_INFO),
                                          .stage = stage("lowered.spv", VK_SHADER_STAGE_COMPUTE_BIT),
                                          .layout = layout};
        CHECK(vkCreateComputePipelines(device, 0, 1, &ci, NULL, &compute));
        vkDestroyShaderModule(device, ci.stage.module, NULL);
        vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, compute);
        vkCmdBindDescriptorSets(cmd, VK_PIPELINE_BIND_POINT_COMPUTE, layout, 0, 1, &set, 0, NULL);
        vkCmdDispatch(cmd, num, 1, 1);
        VkMemoryBarrier sync = {INFO(MEMORY_BARRIER), .srcAccessMask = VK_ACCESS_SHADER_WRITE_BIT,
                                .dstAccessMask = VK_ACCESS_VERTEX_ATTRIBUTE_READ_BIT};
        vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT, VK_PIPELINE_STAGE_VERTEX_INPUT_BIT, 0,
                             1, &sync, 0, NULL, 0, NULL);
    }

    VkFormat format = VK_FORMAT_R8G8B8A8_UNORM;
    VkImageCreateInfo ii = {INFO(IMAGE_CREATE_INFO),
                            .imageType = VK_IMAGE_TYPE_2D,
                            .format = format,
                            .extent = {Side, Side, 1},
                            .mipLevels = 1,
                            .arrayLayers = 1,
                            .samples = 1,
                            .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT};
    VkImage image;
    CHECK(vkCreateImage(device, &ii, NULL, &image));
    VkMemoryRequirements req;
    vkGetImageMemoryRequirements(device, image, &req);
    VkDeviceMemory mem = allocate(req, 0);
    CHECK(vkBindImageMemory(device, image, mem, 0));
    VkImageSubresourceRange range = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    VkImageViewCreateInfo vi = {INFO(IMAGE_VIEW_CREATE_INFO), .image = image,
                                .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = format,
                                .subresourceRange = range};
    VkImageView view;
    CHECK(vkCreateImageView(device, &vi, NULL, &view));
    VkImageMemoryBarrier barrier = {INFO(IMAGE_MEMORY_BARRIER),
                                    .image = image,
                                    .subresourceRange = range,
                                    .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
                                    .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
                                    .newLayout = VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
                                    .dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT};
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT,
                         VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, 0, 0, NULL, 0, NULL, 1, &barrier);
    VkRect2D rect = {{0, 0}, {Side, Side}};
    VkRenderingAttachmentInfo attachment = {
        INFO(RENDERING_ATTACHMENT_INFO), .imageView = view, .imageLayout = barrier.newLayout,
        .loadOp = VK_ATTACHMENT_LOAD_OP_CLEAR, .storeOp = VK_ATTACHMENT_STORE_OP_STORE};
    VkRenderingInfo render = {INFO(RENDERING_INFO), .renderArea = rect, .layerCount = 1,
                              .colorAttachmentCount = 1, .pColorAttachments = &attachment};
    vkCmdBeginRendering(cmd, &render);
    VkPipelineShaderStageCreateInfo stages[3] = {stage("point.spv", VK_SHADER_STAGE_VERTEX_BIT),
                                                 stage("red.spv", VK_SHADER_STAGE_FRAGMENT_BIT)};
    if (!stride)
        stages[2] = stage(argv[1], VK_SHADER_STAGE_GEOMETRY_BIT);
    VkVertexInputBindingDescription binding = {0, 16, 0};
    VkVertexInputAttributeDescription attribute = {0, 0, VK_FORMAT_R32G32B32A32_SFLOAT, 0};
    VkPipelineVertexInputStateCreateInfo vertex = {
        INFO(PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO), .vertexBindingDescriptionCount = 1,
        .pVertexBindingDescriptions = &binding, .vertexAttributeDescriptionCount = 1,
        .pVertexAttributeDescriptions = &attribute};
    VkPipelineInputAssemblyStateCreateInfo assembly = {INFO(PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO),
                                                       .topology = (stride || width == 3)
                                                                       ? VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST
                                                                       : VK_PRIMITIVE_TOPOLOGY_POINT_LIST};
    VkViewport viewport = {0, 0, Side, Side, 0, 1};
    VkPipelineViewportStateCreateInfo vs = {INFO(PIPELINE_VIEWPORT_STATE_CREATE_INFO), .viewportCount = 1,
                                            .pViewports = &viewport, .scissorCount = 1, .pScissors = &rect};
    VkPipelineRasterizationStateCreateInfo rs = {
        INFO(PIPELINE_RASTERIZATION_STATE_CREATE_INFO), .cullMode = VK_CULL_MODE_BACK_BIT,
        .polygonMode = mode, .frontFace = VK_FRONT_FACE_COUNTER_CLOCKWISE, .lineWidth = 1};
    VkPipelineMultisampleStateCreateInfo ms = {INFO(PIPELINE_MULTISAMPLE_STATE_CREATE_INFO),
                                               .rasterizationSamples = 1};
    VkPipelineColorBlendAttachmentState blend = {.colorWriteMask = 15};
    VkPipelineColorBlendStateCreateInfo bs = {INFO(PIPELINE_COLOR_BLEND_STATE_CREATE_INFO),
                                              .attachmentCount = 1, .pAttachments = &blend};
    VkPipelineRenderingCreateInfo rendering = {INFO(PIPELINE_RENDERING_CREATE_INFO),
                                               .colorAttachmentCount = 1, .pColorAttachmentFormats = &format};
    VkGraphicsPipelineCreateInfo graphics = {INFO(GRAPHICS_PIPELINE_CREATE_INFO),
                                             .pNext = &rendering,
                                             .layout = layout,
                                             .stageCount = stride ? 2 : 3,
                                             .pStages = stages,
                                             .pVertexInputState = &vertex,
                                             .pInputAssemblyState = &assembly,
                                             .pViewportState = &vs,
                                             .pRasterizationState = &rs,
                                             .pMultisampleState = &ms,
                                             .pColorBlendState = &bs};
    VkPipeline pipeline;
    CHECK(vkCreateGraphicsPipelines(device, 0, 1, &graphics, NULL, &pipeline));
    vkCmdBindPipeline(cmd, VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
    VkDeviceSize offset = 0;
    vkCmdBindVertexBuffers(cmd, 0, 1, stride ? &output.handle : &input.handle, &offset);
    vkCmdDraw(cmd, num * (stride ? (unsigned)stride : width), 1, 0, 0);
    vkCmdEndRendering(cmd);
    barrier.srcAccessMask = barrier.dstAccessMask;
    barrier.dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT;
    barrier.oldLayout = barrier.newLayout;
    barrier.newLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL;
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
                         0, 0, NULL, 0, NULL, 1, &barrier);
    VkBufferImageCopy copy = {.imageSubresource = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1},
                              .imageExtent = ii.extent};
    vkCmdCopyImageToBuffer(cmd, image, barrier.newLayout, pixels.handle, 1, &copy);
    VkMemoryBarrier read = {INFO(MEMORY_BARRIER), .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT,
                            .dstAccessMask = VK_ACCESS_HOST_READ_BIT};
    vkCmdPipelineBarrier(cmd, VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_HOST_BIT, 0, 1, &read, 0,
                         NULL, 0, NULL);
    CHECK(vkEndCommandBuffer(cmd));
    VkSubmitInfo submit = {INFO(SUBMIT_INFO), .commandBufferCount = 1, .pCommandBuffers = &cmd};
    CHECK(vkQueueSubmit(queue, 1, &submit, 0));
    CHECK(vkQueueWaitIdle(queue));
    unsigned red = 0;
    for (unsigned i = 0; i < Side * Side; i++)
        red += ((uint32_t *)pixels.data)[i] == 0xff0000ff;
    fprintf(stderr, "%u red pixels\n", red);
    if (fwrite(pixels.data, 1, Bytes, stdout) != Bytes)
        return 1;
    vkDestroyCommandPool(device, pool, NULL);
    vkDestroyPipeline(device, pipeline, NULL);
    vkDestroyPipeline(device, compute, NULL);
    for (unsigned i = 0; i < graphics.stageCount; i++)
        vkDestroyShaderModule(device, stages[i].module, NULL);
    vkDestroyDescriptorPool(device, descriptorPool, NULL);
    vkDestroyPipelineLayout(device, layout, NULL);
    vkDestroyDescriptorSetLayout(device, setLayout, NULL);
    vkDestroyImageView(device, view, NULL);
    vkDestroyImage(device, image, NULL);
    vkFreeMemory(device, mem, NULL);
    Buffer buffers[] = {input, output, pixels};
    for (int i = 0; i < 3; i++) {
        vkUnmapMemory(device, buffers[i].memory);
        vkDestroyBuffer(device, buffers[i].handle, NULL);
        vkFreeMemory(device, buffers[i].memory, NULL);
    }
    vkDestroyDevice(device, NULL);
    vkDestroyInstance(instance, NULL);
    if (mode == VK_POLYGON_MODE_LINE)
        return red > 16 && red < 256 ? 0 : 1;
    if (mode == VK_POLYGON_MODE_POINT)
        return red == (width == 1 ? 16 : 8) ? 0 : 1;
    return red == 256 ? 0 : 1;
}
