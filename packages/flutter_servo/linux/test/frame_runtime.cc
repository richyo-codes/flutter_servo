extern "C" void release_frame(void* released) {
  *static_cast<bool*>(released) = true;
}
