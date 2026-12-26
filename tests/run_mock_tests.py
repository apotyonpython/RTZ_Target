"""Optional Linux runner using liblua5.4, for syntax + mocked behavior only."""
import ctypes as C, ctypes.util, os, sys
from pathlib import Path
root=Path(__file__).resolve().parents[1]
os.chdir(root)
name=ctypes.util.find_library("lua5.4")
if not name: raise SystemExit("Install Lua 5.4 or run lua tests/run_mock_tests.lua")
L=C.CDLL(name)
L.luaL_newstate.restype=C.c_void_p
L.luaL_openlibs.argtypes=[C.c_void_p]
L.luaL_loadfilex.argtypes=[C.c_void_p,C.c_char_p,C.c_char_p]
L.lua_pcallk.argtypes=[C.c_void_p,C.c_int,C.c_int,C.c_int,C.c_longlong,C.c_void_p]
L.lua_tolstring.argtypes=[C.c_void_p,C.c_int,C.POINTER(C.c_size_t)]
L.lua_tolstring.restype=C.c_char_p
L.lua_close.argtypes=[C.c_void_p]
s=L.luaL_newstate()
try:
    L.luaL_openlibs(s)
    rc=L.luaL_loadfilex(s,os.fsencode(sys.argv[1] if len(sys.argv)>1 else "tests/run_mock_tests.lua"),None)
    if rc==0: rc=L.lua_pcallk(s,0,-1,0,0,None)
    if rc: raise SystemExit(L.lua_tolstring(s,-1,None).decode("utf-8", "replace"))
finally: L.lua_close(s)
