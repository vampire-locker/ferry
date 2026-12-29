// Package i18n localizes helper messages from embedded JSON tables.
package i18n

import (
	"embed"
	"encoding/json"
	"os"
	"strings"
	"sync"
)

//go:embed locales/*.json
var resources embed.FS

var (
	mu              sync.RWMutex
	currentLanguage = "zh-Hans"
	messages        map[string]string
	catalogCache    = map[string]map[string]string{}
)

func init() {
	SetLanguage(os.Getenv("FERRY_LANGUAGE"))
}

func loadCatalog(language string) (string, map[string]string) {
	trimmed := strings.TrimSpace(language)
	if trimmed == "" {
		trimmed = "zh-Hans"
	}
	if cached, ok := catalogCache[trimmed]; ok {
		return trimmed, cached
	}
	data, err := resources.ReadFile("locales/" + trimmed + ".json")
	if err != nil {
		base := strings.SplitN(trimmed, "-", 2)[0]
		data, err = resources.ReadFile("locales/" + base + ".json")
	}
	if err != nil {
		catalogCache[trimmed] = nil
		return trimmed, nil
	}
	var result map[string]string
	if json.Unmarshal(data, &result) != nil {
		catalogCache[trimmed] = nil
		return trimmed, nil
	}
	catalogCache[trimmed] = result
	return trimmed, result
}

// SetLanguage updates the active message catalog for subsequent calls.
// Callers in --serve mode should only switch between tasks so a single
// transfer never mixes languages.
func SetLanguage(language string) {
	mu.Lock()
	defer mu.Unlock()
	resolved, catalog := loadCatalog(language)
	currentLanguage = resolved
	messages = catalog
}

// Language returns the currently configured language tag.
func Language() string {
	mu.RLock()
	defer mu.RUnlock()
	return currentLanguage
}

// Text returns the development-language source if a translation is missing.
// Callers keep fmt formatting/error wrapping so %w semantics remain intact.
func Text(source string) string {
	mu.RLock()
	catalog := messages
	mu.RUnlock()
	if translated, ok := catalog[source]; ok {
		return translated
	}
	return source
}
