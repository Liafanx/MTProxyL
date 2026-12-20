//go:build !linux && !darwin && !freebsd

package mtproxylctl

import "os/exec"

func configureCancellation(cmd *exec.Cmd, immediate bool) {}
