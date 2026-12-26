//go:build !darwin && !linux

package app

import "errors"

// The prompt protocol serves the Mac app. Linux is included so that its tests
// run there too.
const promptProtocolSupported = false

func disableEcho(int) (func(), error) {
	return nil, errors.New("structured prompts are not supported on this platform")
}
