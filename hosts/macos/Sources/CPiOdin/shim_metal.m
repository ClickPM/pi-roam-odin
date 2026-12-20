#include "CPiOdin.h"

#ifndef PI_ODIN_STATIC

#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

void pi_odin_shim_clear(void *metal_layer, float w, float h, float scale, bool dark, bool translucent,
	bool live_resize, uint64_t *drawables)
{
	@autoreleasepool {
		CAMetalLayer *layer = (__bridge CAMetalLayer *)metal_layer;
		if (layer == nil || w <= 0 || h <= 0) return;
		static id<MTLDevice> device = nil;
		static id<MTLCommandQueue> queue = nil;
		if (device == nil) device = MTLCreateSystemDefaultDevice();
		if (device == nil) return;
		if (queue == nil) queue = [device newCommandQueue];
		if (layer.device == nil) layer.device = device;
		layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
		layer.drawableSize = CGSizeMake(w * scale, h * scale);
		layer.opaque = !translucent;
		id<CAMetalDrawable> drawable = [layer nextDrawable];
		if (drawable == nil) return;
		if (drawables) (*drawables)++;
		MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
		double alpha = translucent ? 0.5 : 1.0;
		double gray = dark ? 0.11 : 0.96;
		pass.colorAttachments[0].texture = drawable.texture;
		pass.colorAttachments[0].loadAction = MTLLoadActionClear;
		pass.colorAttachments[0].storeAction = MTLStoreActionStore;
		pass.colorAttachments[0].clearColor = MTLClearColorMake(gray * alpha, gray * alpha, (gray + 0.01) * alpha, alpha);
		id<MTLCommandBuffer> commands = [queue commandBuffer];
		id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
		[encoder endEncoding];
		if (live_resize) {
			[commands commit];
			[commands waitUntilScheduled];
			[drawable present];
		} else {
			[commands presentDrawable:drawable];
			[commands commit];
		}
	}
}

#else
typedef int pi_odin_static_mode_empty_translation_unit;
#endif
