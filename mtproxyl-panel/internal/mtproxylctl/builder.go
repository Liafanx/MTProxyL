package mtproxylctl

import (
	"context"
	"encoding/json"
	"errors"
	"os/exec"
)

type InstallPreview struct {
	Command string   `json:"command"`
	Notes   []string `json:"notes"`
}

var ErrInstallOptions = errors.New("проверьте параметры установки")

func (c *Client) BuildInstall(ctx context.Context, fields map[string]string) (*InstallPreview, error) {
	data, err := json.Marshal(fields)
	if err != nil {
		return nil, err
	}
	out, err := c.runWithStdin(ctx, string(data)+"\n", "builder", "--json")
	if err != nil {
		var cmd *CommandError
		var exit *exec.ExitError
		if errors.As(err, &cmd) && errors.As(cmd.Err, &exit) && exit.ExitCode() == 2 && cmd.Output != "" {
			return nil, errors.Join(ErrInstallOptions, errors.New(cmd.Output))
		}
		return nil, err
	}
	var preview InstallPreview
	if json.Unmarshal([]byte(out), &preview) != nil || preview.Command == "" || preview.Notes == nil {
		return nil, errors.New("не удалось прочитать ответ конструктора")
	}
	return &preview, nil
}
