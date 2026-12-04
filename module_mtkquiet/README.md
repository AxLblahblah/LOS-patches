# ⛔ DEPRECATED — DO NOT INSTALL

ice_mtkquiet v1 is broken by design: Linux delivers SIGKILL to the whole
process, not just the target thread, so "kill the spinning thread" actually
killed the entire mtkpower service -> client binder freeze -> crash.

Use module_mtkpowerfix (libpowerhal _waitRsploop sleep-poll patch) instead.
