package app

import (
	"fmt"
	"os"

	"golang.org/x/sys/unix"
)

func openTerminalPair() (*os.File, *os.File, error) {
	master, err := os.OpenFile("/dev/ptmx", os.O_RDWR|unix.O_NOCTTY, 0)
	if err != nil {
		return nil, nil, err
	}
	var info unix.Stat_t
	err = unix.IoctlSetInt(int(master.Fd()), unix.TIOCPTYGRANT, 0)
	if err == nil {
		err = unix.IoctlSetInt(int(master.Fd()), unix.TIOCPTYUNLK, 0)
	}
	if err == nil {
		err = unix.Fstat(int(master.Fd()), &info)
	}
	if err != nil {
		_ = master.Close()
		return nil, nil, err
	}
	// The master's minor number is the number in the other side's name.
	slave, err := os.OpenFile(fmt.Sprintf("/dev/ttys%03d", unix.Minor(uint64(info.Rdev))), os.O_RDWR|unix.O_NOCTTY, 0)
	return master, slave, err
}
