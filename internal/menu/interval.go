package menu

import "strings"

func intervalLabel(interval string) string {
	value := interval[:len(interval)-1]
	if strings.HasSuffix(interval, "s") {
		return value + " s"
	}
	return value + " min"
}
