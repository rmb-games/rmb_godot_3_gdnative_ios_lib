# iOS library invariants

Keep the Godot-facing class, method and signal names case sensitive. Preserve legacy spellings.
Use the GDNative C ABI. Never embed application credentials, tracking tokens or private game assets.
Keep UIKit and callbacks into Godot on the main thread. Invalidate asynchronous callbacks during teardown.
