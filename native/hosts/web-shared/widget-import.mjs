// JavaScript counterpart to publish_widgets in web_view.mojo.
export function widgetImport(readText, accept) {
  return function publishWidget(
    id, parent, kind, textPtr, textLen, labelPtr, labelLen, hintPtr, hintLen, enabled, checked,
    axis, justify, align, layout, columns, spacing, padding, width, height,
    fill, ink, border, borderWidth, radius, font
  ) {
    accept({
      id, parent, kind,
      text: readText(textPtr, textLen),
      label: readText(labelPtr, labelLen),
      hint: readText(hintPtr, hintLen),
      enabled: Boolean(enabled), checked: Boolean(checked),
      axis, justify, align, layout, columns, spacing, padding, width, height,
      fill, ink, border, borderWidth, radius, font,
    });
  };
}
