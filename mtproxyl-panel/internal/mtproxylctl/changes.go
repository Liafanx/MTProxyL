package mtproxylctl

import (
	"context"
	"encoding/json"
	"errors"
	"regexp"
)

type ChangeField struct {
	Key    string `json:"key"`
	Before string `json:"before"`
	After  string `json:"after"`
}
type Change struct {
	At      string        `json:"at"`
	Source  string        `json:"source"`
	Action  string        `json:"action"`
	Status  string        `json:"status"`
	Seconds int           `json:"seconds"`
	Fields  []ChangeField `json:"fields"`
	Total   int           `json:"total"`
}
type Changes struct {
	Pending *struct {
		ID       string `json:"id"`
		Deadline int64  `json:"deadline"`
		Kind     string `json:"kind"`
	} `json:"pending"`
	Events []Change `json:"events"`
}

func (c *Client) Changes(ctx context.Context) (*Changes, error) {
	out, err := c.run(ctx, "changes", "--json")
	var res Changes
	if err != nil || json.Unmarshal([]byte(out), &res) != nil || res.Events == nil {
		return nil, errors.New("Журнал недоступен. Проверьте обновление MTProxyL и прав панели.")
	}
	return &res, nil
}

var changeID = regexp.MustCompile("^[0-9a-f]{24}$")
var ErrChange = errors.New("Неверное действие или номер изменения")

func (c *Client) ResolveChange(ctx context.Context, action, id string) error {
	if (action != "confirm" && action != "undo") || !changeID.MatchString(id) {
		return ErrChange
	}
	_, err := c.run(ctx, "changes", action, id)
	return err
}
