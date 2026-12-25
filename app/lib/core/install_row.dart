/// One row of the OPTIONS list of the official install (08 GD5).
class InstallRow {
  const InstallRow(this.kind, this.text, {this.index = -1, this.checked = false, this.enabled = true, this.size = '', this.page, this.forExtra = false});

  /// heading, client (one choice), extra (check box), note (dim line), link (clickable source URL), web (a page, no download).
  final String kind;
  final String text;

  /// The client or extra index.
  final int index;
  final bool checked, enabled;

  /// True when a `link` row belongs to an `extra` checkbox item rather than the selected client.
  final bool forExtra;

  /// Size column: "..." while looked up, a size, "web page", "not available".
  final String size;
  final String? page;
}
