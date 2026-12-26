package app

import (
	"bytes"
	"os"
	"unsafe"

	"golang.org/x/sys/unix"
)

func openTerminalPair() (*os.File, *os.File, error) {
	master, err := os.OpenFile("/dev/ptmx", os.O_RDWR|unix.O_NOCTTY, 0)
	if err != nil {
		return nil, nil, err
	}
	var name [128]byte
	for _, step := range []struct {
		request  uintptr
		argument unsafe.Pointer
	}{{unix.TIOCPTYGRANT, nil}, {unix.TIOCPTYUNLK, nil}, {unix.TIOCPTYGNAME, unsafe.Pointer(&name[0])}} {
		if _, _, code := unix.Syscall(unix.SYS_IOCTL, master.Fd(), step.request, uintptr(step.argument)); code != 0 {
			_ = master.Close()
			return nil, nil, code
		}
	}
	slave, err := os.OpenFile(string(name[:bytes.IndexByte(name[:], 0)]), os.O_RDWR|unix.O_NOCTTY, 0)
	return master, slave, err
}
