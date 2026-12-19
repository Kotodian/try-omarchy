CXXFLAGS := -std=c++17 -O1 -Icross
SOURCES := spirv_cross spirv_parser spirv_cross_parsed_ir spirv_cfg spirv_glsl
ICD ?= /usr/share/vulkan/icd.d
REFERENCE ?= $(firstword $(wildcard $(ICD)/lvp_icd*.json))
TARGET ?= $(ICD)/virtio_icd.json

.PHONY: check
check: lower render point.spv red.spv expand.spv triangles.spv
	test -f "$(REFERENCE)" && test -f "$(TARGET)"
	! ./lower point.spv
	@set -e; for shader in expand.spv triangles.spv; do \
		echo "$$shader"; \
		params=$$(./lower "$$shader"); set -- $$params; \
		test "$$2" -gt 0; \
		glslangValidator -V lowered.comp -o lowered.spv; \
		spirv-val lowered.spv; \
		VK_DRIVER_FILES="$(REFERENCE)" ./render "$$shader" "$$1" 0 > reference.rgba; \
		VK_DRIVER_FILES="$(TARGET)" ./render "$$shader" "$$1" "$$2" > compute.rgba; \
		cmp reference.rgba compute.rgba; \
	done

lower: lower.o $(addsuffix .o,$(SOURCES))
	$(CXX) $^ -o $@

%.o: cross/%.cpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

render: render.c
	$(CC) -Wall -Wextra -Iinclude $< -lvulkan -o $@

%.spv: %.geom
	glslangValidator -V $< -o $@
%.spv: %.vert
	glslangValidator -V $< -o $@
%.spv: %.frag
	glslangValidator -V $< -o $@

.PHONY: native
native: render point.spv red.spv expand.spv triangles.spv
	test -f "$(TARGET)"
	@set -e; for pair in 'expand 1' 'triangles 3'; do \
		set -- $$pair; \
		for mode in '' line point; do \
			echo "$$1 $${mode:-fill}"; \
			VK_DRIVER_FILES="$(TARGET)" ./render "$$1.spv" "$$2" 0 $$mode > "$$1-$${mode:-fill}.rgba"; \
		done; \
	done
