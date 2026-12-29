package i18n

import (
	"sync"
	"testing"
)

func TestRuntimeLanguageSwitchAndConcurrency(t *testing.T) {
	previous := Language()
	defer SetLanguage(previous)

	SetLanguage("zh-Hans")
	if got := Text("未知操作"); got != "未知操作" {
		t.Fatalf("expected Chinese source string, got %q", got)
	}
	SetLanguage("en")
	if got := Text("未知操作"); got != "Unknown operation" {
		t.Fatalf("expected English translation, got %q", got)
	}
	SetLanguage("en-US")
	if got := Text("下载完成"); got != "Download complete" {
		t.Fatalf("expected base-tag fallback translation, got %q", got)
	}
	SetLanguage("zh-Hans")
	if got := Text("下载完成"); got != "下载完成" {
		t.Fatalf("expected Chinese after switching back, got %q", got)
	}

	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(id int) {
			defer wg.Done()
			for j := 0; j < 50; j++ {
				if (id+j)%2 == 0 {
					SetLanguage("en")
				} else {
					SetLanguage("zh-Hans")
				}
				_ = Text("正在连接手机…")
			}
		}(i)
	}
	wg.Wait()
}
