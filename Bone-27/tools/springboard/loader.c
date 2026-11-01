// dyld runs this when the library is loaded into a process; the Swift side
// checks it is SpringBoard before doing anything.
void bone_springboard_start(void);
__attribute__((constructor)) static void bone_loader(void) { bone_springboard_start(); }
