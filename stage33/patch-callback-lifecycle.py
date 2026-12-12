"""Prevent accumulating legacy C socket callbacks across engine restarts.

Apply only to pinned disposable Windows bindings. Existing C ABI retained.
"""
from pathlib import Path
import sys

p = Path(sys.argv[1]) / "main.go"
s = p.read_text(encoding="utf-8")
old = '''func amnezia_xray_setsockcallback(cb C.amnezia_xray_sockcallback, ctx unsafe.Pointer) *C.char {
	err := internet.RegisterDialerController(func(net, addr string, conn syscall.RawConn) error {
		conn.Control(func(fd uintptr) {
			C.amnezia_xray_invokesockcallback(cb, C.uintptr_t(fd), ctx)
		})
		return nil
	})

	if err != nil {
		return C.CString(err.Error())
	}

	return nil
}'''
new = '''func amnezia_xray_setsockcallback(cb C.amnezia_xray_sockcallback, ctx unsafe.Pointer) *C.char {
	voprenCallbackMu.Lock()
	defer voprenCallbackMu.Unlock()
	if !voprenCallbackRegistered {
		err := internet.RegisterDialerController(func(net, addr string, conn syscall.RawConn) error {
			voprenCallbackMu.RLock()
			defer voprenCallbackMu.RUnlock()
			if voprenCallback == nil { return nil }
			return conn.Control(func(fd uintptr) {
				C.amnezia_xray_invokesockcallback(voprenCallback, C.uintptr_t(fd), voprenCallbackContext)
			})
		})
		if err != nil { return C.CString(err.Error()) }
		voprenCallbackRegistered = true
	}
	voprenCallback = cb
	voprenCallbackContext = ctx
	return nil
}'''
anchor = "var inboundPorts = map[int]struct{}{}\n"
vars = '''var (
	voprenCallbackMu sync.RWMutex
	voprenCallbackRegistered bool
	voprenCallback C.amnezia_xray_sockcallback
	voprenCallbackContext unsafe.Pointer
)
'''
if s.count(old) != 1 or s.count(anchor) != 1:
    raise SystemExit("Unexpected native callback anchor")
s = s.replace(old, new).replace(anchor, anchor + vars)
p.write_text(s, encoding="utf-8")
