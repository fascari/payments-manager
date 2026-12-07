package menu

type list []Item

func (l *list) add(text string, opts ...option) {
	item := Item{Text: text}
	for _, opt := range opts {
		opt(&item)
	}
	*l = append(*l, item)
}

func (l *list) append(item Item) {
	*l = append(*l, item)
}

func (l *list) separator() {
	*l = append(*l, Item{Separator: true})
}
