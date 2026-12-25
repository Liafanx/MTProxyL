//go:build unix

package logs

import (
	"os/exec"
	"syscall"
)

// configureProcessGroup помещает дочерний процесс (включая sudo + journalctl/docker)
// в свою группу процессов, чтобы отмена контекста завершала всю цепочку без сирот.
func configureProcessGroup(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error {
		if cmd.Process != nil {
			return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
		}
		return nil
	}
}
