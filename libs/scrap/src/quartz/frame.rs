use std::{io, ops, ptr, slice};

use super::ffi::*;

pub struct Frame {
    surface: IOSurfaceRef,
    inner: &'static [u8],
    bgra: Vec<u8>,
    bgra_stride: usize,
}

impl Frame {
    pub unsafe fn new(surface: IOSurfaceRef) -> Frame {
        CFRetain(surface);
        IOSurfaceIncrementUseCount(surface);

        IOSurfaceLock(surface, SURFACE_LOCK_READ_ONLY, ptr::null_mut());

        let inner = slice::from_raw_parts(
            IOSurfaceGetBaseAddress(surface) as *const u8,
            IOSurfaceGetAllocSize(surface),
        );

        Frame {
            surface,
            inner,
            bgra: Vec::new(),
            bgra_stride: 0,
        }
    }

    #[inline]
    pub fn inner(&self) -> &[u8] {
        self.inner
    }

    pub fn stride(&self) -> usize {
        self.bgra_stride
    }

    pub(crate) fn bgra_plane(
        &self,
        width: usize,
        height: usize,
    ) -> io::Result<(&[u8], usize, usize)> {
        // The IOSurface stays locked until this frame is dropped. The plane
        // address can differ from IOSurfaceGetBaseAddress, so build the slice
        // from the plane itself instead of assuming it is inside `inner`.
        let (plane, stride, surface_height) = unsafe {
            (
                IOSurfaceGetBaseAddressOfPlane(self.surface, 0),
                IOSurfaceGetBytesPerRowOfPlane(self.surface, 0),
                IOSurfaceGetHeightOfPlane(self.surface, 0),
            )
        };
        if plane.is_null() || stride == 0 || surface_height == 0 {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "IOSurface BGRA plane is unavailable",
            ));
        }
        if stride < width.saturating_mul(4) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "IOSurface BGRA stride is smaller than the display width",
            ));
        }
        let rows = height.min(surface_height);
        if rows != height {
            hbb_common::log::warn!(
                "Quartz frame height differs from IOSurface height: requested={}, surface={}",
                height,
                surface_height,
            );
        }
        let length = stride.checked_mul(rows).ok_or(io::ErrorKind::InvalidData)?;
        let pixels = unsafe { slice::from_raw_parts(plane as *const u8, length) };
        Ok((pixels, stride, rows))
    }

    pub fn surface_to_bgra(&mut self, h: usize) {
        if let Ok((pixels, stride, _)) = self.bgra_plane(0, h) {
            self.bgra = pixels.to_vec();
            self.bgra_stride = stride;
        }
    }
}

impl ops::Deref for Frame {
    type Target = [u8];
    fn deref<'a>(&'a self) -> &'a [u8] {
        &self.bgra
    }
}

impl Drop for Frame {
    fn drop(&mut self) {
        unsafe {
            IOSurfaceUnlock(self.surface, SURFACE_LOCK_READ_ONLY, ptr::null_mut());

            IOSurfaceDecrementUseCount(self.surface);
            CFRelease(self.surface);
        }
    }
}
