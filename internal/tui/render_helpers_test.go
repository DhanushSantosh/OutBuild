package tui

import "github.com/DhanushSantosh/OutBuild/internal/service"

// RenderForTest renders actor's control room at a fixed terminal size.
func RenderForTest(s *service.Service, actor string, w, h int) (string, error) {
	m, e := New(s, actor)
	if e != nil {
		return "", e
	}
	m.width = w
	m.height = h
	return m.View().Content, nil
}
