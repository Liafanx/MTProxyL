//go:build linux || darwin || freebsd

package mtproxylctl

import (
	"os/exec"
	"syscall"
	"time"
)

func configureCancellation(cmd *exec.Cmd, immediate bool) {
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	signal := syscall.SIGTERM
	if immediate {
		signal = syscall.SIGKILL
	}
	cmd.Cancel = func() error { return syscall.Kill(-cmd.Process.Pid, signal) }
	cmd.WaitDelay = 5 * time.Second
}
