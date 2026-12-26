//go:build darwin || linux

package app

import "golang.org/x/sys/unix"

const promptProtocolSupported = true

// disableEcho turns terminal echo off and returns a function that restores it.
func disableEcho(descriptor int) (func(), error) {
	settings, err := unix.IoctlGetTermios(descriptor, getTermios)
	if err != nil {
		return nil, err
	}
	quiet := *settings
	quiet.Lflag &^= unix.ECHO
	if err = unix.IoctlSetTermios(descriptor, setTermios, &quiet); err != nil {
		return nil, err
	}
	return func() { _ = unix.IoctlSetTermios(descriptor, setTermios, settings) }, nil
}
