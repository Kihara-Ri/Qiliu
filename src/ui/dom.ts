export function element<T extends HTMLElement>(id: string): T {
  const found = document.getElementById(id);
  if (!found) throw new Error(`Missing required element: ${id}`);
  return found as T;
}

export function setAvatar(image: HTMLImageElement, source: string): void {
  if (!source) {
    image.hidden = true;
    image.removeAttribute("src");
    return;
  }
  if (image.src !== source) image.src = source;
  image.hidden = false;
  image.onerror = () => {
    image.hidden = true;
  };
}

export function isPrimaryShortcut(event: KeyboardEvent, key: string): boolean {
  return (event.metaKey || event.ctrlKey)
    && !event.altKey
    && event.key.toLowerCase() === key;
}
