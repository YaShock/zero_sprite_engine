package engine

// Compute programs over images and buffers (vk_resources.odin), recorded into the frame between
// begin_frame and end_frame: a SPIR-V module, one descriptor set with its resources at bindings
// 0..n-1 in the order given, and push constants. Programs that draw are in vk_raster.odin.
//
// Each run is a timed pass named after its program (gpu_pass), with a barrier after it, so the
// next pass sees what it wrote.

import "core:fmt"
import vk "vendor:vulkan"

// A resource of a program
Binding :: union {
	^Image, // a storage image
	^Buffer, // a storage buffer
	Sampled,
	Uniform,
	Texels,
	Table,
}

// An image in GENERAL layout read through a sampler (a combined image sampler)
Sampled :: struct {
	image:   ^Image,
	sampler: vk.Sampler,
}

// A buffer read as a uniform buffer: data every lane reads alike, which the constant cache
// broadcasts (storage buffers aren't kept in L1 on Pascal)
Uniform :: struct {
	buffer: ^Buffer,
}

// A buffer (made with .UNIFORM_TEXEL_BUFFER) read as a uniform texel buffer of a format
// (Buffer<T> in Slang): through the texture cache, which Pascal keeps in L1 (storage buffer reads
// go to L2)
Texels :: struct {
	buffer: ^Buffer,
	format: vk.Format,
}

// A uniform buffer and, at binding ROWS_BINDING, the larger rows that go with it, read as a texel
// buffer of uint4 (the world's objects: lib/scene.slang's Top and object_rows). One a program.
Table :: struct {
	buffer, rows: ^Buffer,
}

ROWS_BINDING :: 60

GpuProgram :: struct {
	name:       string, // not copied: it must live as long as the program
	pipeline:   vk.Pipeline,
	layout:     vk.PipelineLayout,
	set_layout: vk.DescriptorSetLayout,
	pool:       vk.DescriptorPool,
	set:        vk.DescriptorSet, // 0: no bindings
	push_size:  u32,
	stages:     vk.ShaderStageFlags, // where the bindings and push constants are seen
	views:      [dynamic]vk.BufferView, // for Texels and Table bindings
}

// A compute program from its SPIR-V, whose entry is `main`
compute_create :: proc(
	name: string,
	spirv: []byte,
	bindings: []Binding,
	push_size: u32 = 0,
) -> (
	p: GpuProgram,
) {
	module := program_module(spirv)
	defer vk.DestroyShaderModule(vkx.device, module, nil)
	program_setup(&p, name, bindings, push_size, {.COMPUTE})
	info := vk.ComputePipelineCreateInfo {
		sType = .COMPUTE_PIPELINE_CREATE_INFO,
		flags = program_flags(),
		stage = {
			sType = .PIPELINE_SHADER_STAGE_CREATE_INFO,
			stage = {.COMPUTE},
			module = module,
			pName = "main",
		},
		layout = p.layout,
	}
	vk_check(
		vk.CreateComputePipelines(vkx.device, vkx.program_cache, 1, &info, nil, &p.pipeline),
		"vkCreateComputePipelines",
	)
	print_statistics(&p)
	return
}

@(private)
program_module :: proc(spirv: []byte) -> (module: vk.ShaderModule) {
	info := vk.ShaderModuleCreateInfo {
		sType    = .SHADER_MODULE_CREATE_INFO,
		codeSize = len(spirv),
		pCode    = cast(^u32)raw_data(spirv),
	}
	vk_check(vk.CreateShaderModule(vkx.device, &info, nil, &module), "vkCreateShaderModule")
	return
}

// A program's layout and descriptor set, seen by `stages`
@(private)
program_setup :: proc(
	p: ^GpuProgram,
	name: string,
	bindings: []Binding,
	push_size: u32,
	stages: vk.ShaderStageFlags,
) {
	p.name, p.push_size, p.stages = name, push_size, stages
	slots := make([dynamic]vk.DescriptorSetLayoutBinding, len(bindings), context.temp_allocator)
	n: BindingCounts
	for b, i in bindings {
		kind: vk.DescriptorType
		switch _ in b {
		case ^Image:
			kind = .STORAGE_IMAGE
			n.images += 1
		case ^Buffer:
			kind = .STORAGE_BUFFER
			n.buffers += 1
		case Sampled:
			kind = .COMBINED_IMAGE_SAMPLER
			n.sampled += 1
		case Uniform:
			kind = .UNIFORM_BUFFER
			n.uniform += 1
		case Texels:
			kind = .UNIFORM_TEXEL_BUFFER
			n.texels += 1
		case Table:
			kind = .UNIFORM_BUFFER
			n.uniform += 1
			n.texels += 1
			append(
				&slots,
				vk.DescriptorSetLayoutBinding {
					binding = ROWS_BINDING,
					descriptorType = .UNIFORM_TEXEL_BUFFER,
					descriptorCount = 1,
					stageFlags = stages,
				},
			)
		}
		slots[i] = {
			binding         = u32(i),
			descriptorType  = kind,
			descriptorCount = 1,
			stageFlags      = stages,
		}
	}
	require_bindings(name, push_size, n)
	vk_check(
		vk.CreateDescriptorSetLayout(
			vkx.device,
			&vk.DescriptorSetLayoutCreateInfo {
				sType = .DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
				bindingCount = u32(len(slots)),
				pBindings = raw_data(slots),
			},
			nil,
			&p.set_layout,
		),
		"vkCreateDescriptorSetLayout",
	)
	push := vk.PushConstantRange {
		stageFlags = stages,
		size       = push_size,
	}
	vk_check(
		vk.CreatePipelineLayout(
			vkx.device,
			&vk.PipelineLayoutCreateInfo {
				sType = .PIPELINE_LAYOUT_CREATE_INFO,
				setLayoutCount = 1,
				pSetLayouts = &p.set_layout,
				pushConstantRangeCount = 1 if push_size > 0 else 0,
				pPushConstantRanges = &push,
			},
			nil,
			&p.layout,
		),
		"vkCreatePipelineLayout",
	)

	sizes := make([dynamic]vk.DescriptorPoolSize, context.temp_allocator)
	for size in ([]vk.DescriptorPoolSize{{.STORAGE_IMAGE, n.images}, {.STORAGE_BUFFER, n.buffers}, {.COMBINED_IMAGE_SAMPLER, n.sampled}, {.UNIFORM_BUFFER, n.uniform}, {.UNIFORM_TEXEL_BUFFER, n.texels}}) {
		if size.descriptorCount > 0 {
			append(&sizes, size)
		}
	}
	if len(sizes) == 0 {
		return
	}
	vk_check(
		vk.CreateDescriptorPool(
			vkx.device,
			&vk.DescriptorPoolCreateInfo {
				sType = .DESCRIPTOR_POOL_CREATE_INFO,
				maxSets = 1,
				poolSizeCount = u32(len(sizes)),
				pPoolSizes = raw_data(sizes),
			},
			nil,
			&p.pool,
		),
		"vkCreateDescriptorPool",
	)
	vk_check(
		vk.AllocateDescriptorSets(
			vkx.device,
			&vk.DescriptorSetAllocateInfo {
				sType = .DESCRIPTOR_SET_ALLOCATE_INFO,
				descriptorPool = p.pool,
				descriptorSetCount = 1,
				pSetLayouts = &p.set_layout,
			},
			&p.set,
		),
		"vkAllocateDescriptorSets",
	)
	program_bind(p, bindings)
}

// Points a program's bindings at other resources, of the same kinds (e.g. after a resize): not
// while a frame in flight uses it (wait_idle)
program_bind :: proc(p: ^GpuProgram, bindings: []Binding) {
	writes := make(
		[dynamic]vk.WriteDescriptorSet,
		len(bindings),
		len(bindings) + 1,
		context.temp_allocator,
	)
	images := make([]vk.DescriptorImageInfo, len(bindings), context.temp_allocator)
	buffers := make([]vk.DescriptorBufferInfo, len(bindings), context.temp_allocator)
	texels := make([]vk.BufferView, len(bindings), context.temp_allocator)
	texel_view :: proc(
		p: ^GpuProgram,
		buffer: ^Buffer,
		format: vk.Format,
	) -> (
		view: vk.BufferView,
	) {
		require_texels(format, buffer.size)
		info := vk.BufferViewCreateInfo {
			sType  = .BUFFER_VIEW_CREATE_INFO,
			buffer = buffer.buffer,
			format = format,
			range  = vk.DeviceSize(vk.WHOLE_SIZE),
		}
		vk_check(vk.CreateBufferView(vkx.device, &info, nil, &view), "vkCreateBufferView")
		append(&p.views, view)
		return
	}
	whole :: proc(buffer: ^Buffer) -> vk.DescriptorBufferInfo {
		return {buffer = buffer.buffer, range = vk.DeviceSize(vk.WHOLE_SIZE)}
	}
	for v in p.views {
		vk.DestroyBufferView(vkx.device, v, nil)
	}
	clear(&p.views)
	for b, i in bindings {
		w := vk.WriteDescriptorSet {
			sType           = .WRITE_DESCRIPTOR_SET,
			dstSet          = p.set,
			dstBinding      = u32(i),
			descriptorCount = 1,
		}
		switch r in b {
		case ^Image:
			images[i] = {
				imageView   = r.view,
				imageLayout = .GENERAL,
			}
			w.descriptorType, w.pImageInfo = .STORAGE_IMAGE, &images[i]
		case ^Buffer:
			buffers[i] = whole(r)
			w.descriptorType, w.pBufferInfo = .STORAGE_BUFFER, &buffers[i]
		case Sampled:
			images[i] = {
				sampler     = r.sampler,
				imageView   = r.image.view,
				imageLayout = .GENERAL,
			}
			w.descriptorType, w.pImageInfo = .COMBINED_IMAGE_SAMPLER, &images[i]
		case Uniform:
			buffers[i] = whole(r.buffer)
			w.descriptorType, w.pBufferInfo = .UNIFORM_BUFFER, &buffers[i]
		case Texels:
			texels[i] = texel_view(p, r.buffer, r.format)
			w.descriptorType, w.pTexelBufferView = .UNIFORM_TEXEL_BUFFER, &texels[i]
		case Table:
			buffers[i] = whole(r.buffer)
			w.descriptorType, w.pBufferInfo = .UNIFORM_BUFFER, &buffers[i]
			texels[i] = texel_view(p, r.rows, .R32G32B32A32_UINT)
			append(
				&writes,
				vk.WriteDescriptorSet {
					sType = .WRITE_DESCRIPTOR_SET,
					dstSet = p.set,
					dstBinding = ROWS_BINDING,
					descriptorCount = 1,
					descriptorType = .UNIFORM_TEXEL_BUFFER,
					pTexelBufferView = &texels[i],
				},
			)
		}
		writes[i] = w
	}
	vk.UpdateDescriptorSets(vkx.device, u32(len(writes)), raw_data(writes), 0, nil)
}

program_destroy :: proc(p: ^GpuProgram) {
	vk.DestroyPipeline(vkx.device, p.pipeline, nil)
	vk.DestroyPipelineLayout(vkx.device, p.layout, nil)
	vk.DestroyDescriptorPool(vkx.device, p.pool, nil)
	vk.DestroyDescriptorSetLayout(vkx.device, p.set_layout, nil)
	for v in p.views {
		vk.DestroyBufferView(vkx.device, v, nil)
	}
	delete(p.views)
	p^ = {}
}

// Binds a program with its resources and push constants (`push` holds push_size bytes)
@(private)
use_program :: proc(
	cmd: vk.CommandBuffer,
	point: vk.PipelineBindPoint,
	p: ^GpuProgram,
	push: rawptr,
) {
	vk.CmdBindPipeline(cmd, point, p.pipeline)
	if p.set != 0 {
		vk.CmdBindDescriptorSets(cmd, point, p.layout, 0, 1, &p.set, 0, nil)
	}
	if p.push_size > 0 {
		vk.CmdPushConstants(cmd, p.layout, p.stages, 0, p.push_size, push)
	}
}

// Runs a compute program in the frame, over enough 8 × 8 groups to cover w × h
compute_run :: proc(p: ^GpuProgram, w, h: u32, push: rawptr = nil) {
	compute_record(frame_commands(), p, {(w + 7) / 8, (h + 7) / 8, 1}, push)
	gpu_pass(p.name)
}

// As compute_run, over the groups an earlier pass wrote at `offset` in `args` (3 u32; the buffer
// needs .INDIRECT_BUFFER)
compute_run_indirect :: proc(p: ^GpuProgram, args: ^Buffer, offset: int, push: rawptr = nil) {
	cmd := frame_commands()
	memory_barrier(
		cmd,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.DRAW_INDIRECT},
		{.INDIRECT_COMMAND_READ},
	)
	use_program(cmd, .COMPUTE, p, push)
	vk.CmdDispatchIndirect(cmd, args.buffer, vk.DeviceSize(offset))
	after_compute(cmd)
	gpu_pass(p.name)
}

// Runs one dispatch outside the frame and waits for it (to build things at the start)
compute_once :: proc(p: ^GpuProgram, groups: [3]u32, push: rawptr = nil) {
	Job :: struct {
		p:      ^GpuProgram,
		groups: [3]u32,
		push:   rawptr,
	}
	run_once(proc(cmd: vk.CommandBuffer, user: rawptr) {
			j := (^Job)(user)
			compute_record(cmd, j.p, j.groups, j.push)
		}, &Job{p, groups, push})
}

// Records a dispatch of whole groups and the barrier after it, not timed
compute_record :: proc(cmd: vk.CommandBuffer, p: ^GpuProgram, groups: [3]u32, push: rawptr = nil) {
	use_program(cmd, .COMPUTE, p, push)
	vk.CmdDispatch(cmd, groups.x, groups.y, groups.z)
	after_compute(cmd)
}

@(private = "file")
after_compute :: proc(cmd: vk.CommandBuffer) {
	memory_barrier(
		cmd,
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_WRITE},
		{.COMPUTE_SHADER},
		{.SHADER_STORAGE_READ, .SHADER_STORAGE_WRITE, .SHADER_SAMPLED_READ},
	)
}

@(private)
program_flags :: proc() -> vk.PipelineCreateFlags {
	return {.CAPTURE_STATISTICS_KHR} if vkx.statistics else {}
}

// Prints the driver's statistics of a program (registers and such), if they were asked for
// (DeviceRequest.statistics)
@(private)
print_statistics :: proc(p: ^GpuProgram) {
	if !vkx.statistics {
		return
	}
	info := vk.PipelineExecutableInfoKHR {
		sType    = .PIPELINE_EXECUTABLE_INFO_KHR,
		pipeline = p.pipeline,
	}
	n: u32
	vk.GetPipelineExecutableStatisticsKHR(vkx.device, &info, &n, nil)
	stats := make([]vk.PipelineExecutableStatisticKHR, n, context.temp_allocator)
	for &s in stats {
		s.sType = .PIPELINE_EXECUTABLE_STATISTIC_KHR
	}
	vk.GetPipelineExecutableStatisticsKHR(vkx.device, &info, &n, raw_data(stats))
	fmt.printf("shader %s:", p.name)
	for &s in stats {
		label := cstring(raw_data(s.name[:]))
		switch s.format {
		case .BOOL32:
			fmt.printf(" %s=%v", label, s.value.b32)
		case .INT64:
			fmt.printf(" %s=%d", label, s.value.i64)
		case .UINT64:
			fmt.printf(" %s=%d", label, s.value.u64)
		case .FLOAT64:
			fmt.printf(" %s=%.2f", label, s.value.f64)
		}
	}
	fmt.println()
}

// ---------------------------------------------------------------------------------------
// Pass times

// The GPU's time for one pass of a frame (gpu_pass)
PassTime :: struct {
	name: string,
	ms:   f64,
}

@(private)
MAX_PASSES :: 127 // a frame; more aren't timed

@(private)
PassTimer :: struct {
	queries: vk.QueryPool, // per frame slot a timestamp at the start and one after each pass
	names:   [FRAMES_IN_FLIGHT][dynamic]string,
	timing:  bool, // this frame (time_passes)
	times:   [dynamic]PassTime, // of the last finished frame
	total:   f64, // ms, their sum; of the frame before while there are none
}

@(private)
pass_timer: PassTimer

// Times this frame's passes (gpu_pass), from here on: call it right after begin_frame, every
// frame. pass_times then has those of the last frame the GPU finished.
time_passes :: proc() {
	t, slot := &pass_timer, vkx.frame
	if t.queries == 0 {
		vk_check(
			vk.CreateQueryPool(
				vkx.device,
				&vk.QueryPoolCreateInfo {
					sType = .QUERY_POOL_CREATE_INFO,
					queryType = .TIMESTAMP,
					queryCount = FRAMES_IN_FLIGHT * (MAX_PASSES + 1),
				},
				nil,
				&t.queries,
			),
			"vkCreateQueryPool",
		)
	}
	first := u32(slot * (MAX_PASSES + 1))
	names := &t.names[slot]
	clear(&t.times)
	ticks: [MAX_PASSES + 1]u64
	n := len(names) + 1
	if len(names) > 0 &&
	   vk.GetQueryPoolResults(
		   vkx.device,
		   t.queries,
		   first,
		   u32(n),
		   n * size_of(u64),
		   &ticks[0],
		   size_of(u64),
		   {._64},
	   ) ==
		   .SUCCESS {
		t.total = 0
		for name, i in names {
			passed := (ticks[i + 1] - ticks[i]) & vkx.timestamp_mask
			ms := f64(passed) * f64(vkx.props.limits.timestampPeriod) / 1e6
			append(&t.times, PassTime{name, ms})
			t.total += ms
		}
	}
	clear(names)
	cmd := frame_commands()
	vk.CmdResetQueryPool(cmd, t.queries, first, MAX_PASSES + 1)
	vk.CmdWriteTimestamp2(cmd, {.ALL_COMMANDS}, t.queries, first)
	t.timing = true
}

// The GPU time of each pass of the last finished frame, in order (time_passes); empty if there is
// none. Valid until the next frame.
pass_times :: proc() -> []PassTime {
	return pass_timer.times[:]
}

// The GPU time of all passes of the last finished frame, in milliseconds (time_passes); unlike
// pass_times it stays while no newer frame has finished
passes_ms :: proc() -> f64 {
	return pass_timer.total
}

// The passes' GPU times added up over several frames, for a program's own measurements
PassSums :: struct {
	passes: [dynamic]PassTime, // each pass's time over all the frames, in order of first use
	frames: int,
}

// Adds the last finished frame's pass times: call it once in each frame to measure, after
// time_passes
pass_sums_add :: proc(s: ^PassSums) {
	times := pass_times()
	if len(times) == 0 {
		return
	}
	next: for t in times {
		for &p in s.passes {
			if p.name == t.name {
				p.ms += t.ms
				continue next
			}
		}
		append(&s.passes, t)
	}
	s.frames += 1
}

pass_sums_clear :: proc(s: ^PassSums) {
	clear(&s.passes)
	s.frames = 0
}

// The milliseconds a frame of the pass named `name`, 0 if it didn't run
pass_mean :: proc(s: ^PassSums, name: string) -> f64 {
	for p in s.passes {
		if p.name == name {
			return p.ms / f64(max(s.frames, 1))
		}
	}
	return 0
}

// Ends a GPU pass named `name` of the commands recorded since the last one (frame_commands): timed
// for pass_times, and, while the profiler runs (ZSE_PROFILE, F3), listed there with the looks as
// "<name> (gpu pass)". The name isn't copied: it must live for some frames.
gpu_pass :: proc(name: string) {
	t, slot := &pass_timer, vkx.frame
	if names := &t.names[slot]; t.timing && len(names) < MAX_PASSES {
		append(names, name)
		vk.CmdWriteTimestamp2(
			vk_cmd(),
			{.ALL_COMMANDS},
			t.queries,
			u32(slot * (MAX_PASSES + 1) + len(names)),
		)
	}
	profile_pass(name)
}

// A new frame: its passes are timed once time_passes is called (vk_start_frame)
@(private)
reset_pass_timer :: proc() {
	pass_timer.timing = false
}

@(private)
close_pass_timer :: proc() {
	vk.DestroyQueryPool(vkx.device, pass_timer.queries, nil)
	for names in pass_timer.names {
		delete(names)
	}
	delete(pass_timer.times)
	pass_timer = {}
}
