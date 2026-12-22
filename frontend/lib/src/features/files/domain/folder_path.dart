/// One folder the person can open. The id is the engine Location ID; the empty
/// id is the This device root, which lists the local places.
class FolderRef {
  const FolderRef({required this.id, required this.title});

  factory FolderRef.fromJson(Map<String, dynamic> json) =>
      FolderRef(id: json['id'] as String, title: json['title'] as String);

  final String id;
  final String title;

  bool get isThisDeviceRoot => id.isEmpty;

  Map<String, dynamic> toJson() => {'id': id, 'title': title};

  @override
  bool operator ==(Object other) =>
      other is FolderRef && other.id == id && other.title == title;

  @override
  int get hashCode => Object.hash(id, title);
}

/// The crumbs from a place down to the open folder. The last crumb is the
/// folder; the first is the place (or This device).
class FolderPath {
  const FolderPath(this.crumbs);

  factory FolderPath.thisDevice() =>
      const FolderPath([FolderRef(id: '', title: 'This device')]);

  factory FolderPath.fromJson(Map<String, dynamic> json) => FolderPath([
    for (final crumb in json['crumbs'] as List? ?? const [])
      FolderRef.fromJson(Map<String, dynamic>.from(crumb as Map)),
  ]);

  final List<FolderRef> crumbs;

  FolderRef get current => crumbs.last;

  String get locationId => current.id;

  /// The This device root: a single crumb with the empty id.
  bool get isThisDeviceRoot => crumbs.length == 1 && current.isThisDeviceRoot;

  FolderPath child(FolderRef folder) => FolderPath([...crumbs, folder]);

  FolderPath upTo(int index) => FolderPath(crumbs.sublist(0, index + 1));

  /// The place this path belongs to: the first crumb.
  FolderRef get place => crumbs.first;

  Map<String, dynamic> toJson() => {
    'crumbs': [for (final crumb in crumbs) crumb.toJson()],
  };

  @override
  bool operator ==(Object other) {
    if (other is! FolderPath || other.crumbs.length != crumbs.length) {
      return false;
    }
    for (var i = 0; i < crumbs.length; i++) {
      if (crumbs[i] != other.crumbs[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(crumbs);
}

/// Back and forward history for one pane. Visiting drops the forward part.
class FilesPane {
  const FilesPane({required this.history, this.cursor = 0});

  factory FilesPane.at(FolderPath path) => FilesPane(history: [path]);

  factory FilesPane.fromJson(Map<String, dynamic> json) {
    final history = [
      for (final entry in json['history'] as List? ?? const [])
        FolderPath.fromJson(Map<String, dynamic>.from(entry as Map)),
    ];
    if (history.isEmpty) return FilesPane.at(FolderPath.thisDevice());
    final cursor = (json['cursor'] as int? ?? 0).clamp(0, history.length - 1);
    return FilesPane(history: history, cursor: cursor);
  }

  final List<FolderPath> history;
  final int cursor;

  FolderPath get current => history[cursor];

  bool get canGoBack => cursor > 0;

  bool get canGoForward => cursor < history.length - 1;

  /// The most folders Back remembers. The history is saved with every step.
  static const historyLimit = 50;

  FilesPane visit(FolderPath path) {
    final from = cursor + 2 - historyLimit;
    final next = [...history.sublist(from < 0 ? 0 : from, cursor + 1), path];
    return FilesPane(history: next, cursor: next.length - 1);
  }

  /// Shows [path] in place of the open folder: Back skips what it replaced.
  FilesPane replace(FolderPath path) =>
      FilesPane(history: [...history.sublist(0, cursor), path], cursor: cursor);

  FilesPane back() =>
      canGoBack ? FilesPane(history: history, cursor: cursor - 1) : this;

  FilesPane forward() =>
      canGoForward ? FilesPane(history: history, cursor: cursor + 1) : this;

  Map<String, dynamic> toJson() => {
    'history': [for (final entry in history) entry.toJson()],
    'cursor': cursor,
  };
}

/// One desktop tab: one pane, or two when the split view is on.
class FilesTab {
  const FilesTab({required this.panes, this.focused = 0});

  factory FilesTab.open(FolderPath path) =>
      FilesTab(panes: [FilesPane.at(path)]);

  factory FilesTab.fromJson(Map<String, dynamic> json) {
    final panes = [
      for (final pane in json['panes'] as List? ?? const [])
        FilesPane.fromJson(Map<String, dynamic>.from(pane as Map)),
    ];
    if (panes.isEmpty || panes.length > 2) {
      return FilesTab.open(FolderPath.thisDevice());
    }
    final focused = (json['focused'] as int? ?? 0).clamp(0, panes.length - 1);
    return FilesTab(panes: panes, focused: focused);
  }

  final List<FilesPane> panes;
  final int focused;

  FilesPane get pane => panes[focused];

  bool get split => panes.length == 2;

  FilesTab mapFocused(FilesPane Function(FilesPane pane) change) => FilesTab(
    panes: [
      for (var i = 0; i < panes.length; i++)
        i == focused ? change(panes[i]) : panes[i],
    ],
    focused: focused,
  );

  FilesTab withFocus(int index) => FilesTab(panes: panes, focused: index);

  /// Split view on: the second pane opens at the focused folder. Off: the
  /// focus returns to the first pane.
  FilesTab toggleSplit() {
    if (split) return FilesTab(panes: [panes.first]);
    return FilesTab(panes: [panes.first, FilesPane.at(pane.current)]);
  }

  Map<String, dynamic> toJson() => {
    'panes': [for (final pane in panes) pane.toJson()],
    'focused': focused,
  };
}

/// The desktop Files tabs. Restored at the next launch.
class FilesWorkspace {
  const FilesWorkspace({required this.tabs, this.active = 0});

  /// First run: one tab on This device.
  factory FilesWorkspace.initial() =>
      FilesWorkspace(tabs: [FilesTab.open(FolderPath.thisDevice())]);

  factory FilesWorkspace.fromJson(Map<String, dynamic> json) {
    final tabs = [
      for (final tab in json['tabs'] as List? ?? const [])
        FilesTab.fromJson(Map<String, dynamic>.from(tab as Map)),
    ];
    if (tabs.isEmpty) return FilesWorkspace.initial();
    final active = (json['active'] as int? ?? 0).clamp(0, tabs.length - 1);
    return FilesWorkspace(tabs: tabs, active: active);
  }

  final List<FilesTab> tabs;
  final int active;

  FilesTab get activeTab => tabs[active];

  FilesWorkspace mapActive(FilesTab Function(FilesTab tab) change) =>
      FilesWorkspace(
        tabs: [
          for (var i = 0; i < tabs.length; i++)
            i == active ? change(tabs[i]) : tabs[i],
        ],
        active: active,
      );

  FilesWorkspace openTab(FolderPath path) =>
      FilesWorkspace(tabs: [...tabs, FilesTab.open(path)], active: tabs.length);

  /// Closing the last tab is a no-op: one tab always stays open.
  FilesWorkspace closeTab(int index) {
    if (tabs.length == 1) return this;
    final remaining = [
      for (var i = 0; i < tabs.length; i++)
        if (i != index) tabs[i],
    ];
    final next = index < active ? active - 1 : active;
    return FilesWorkspace(
      tabs: remaining,
      active: next.clamp(0, remaining.length - 1),
    );
  }

  FilesWorkspace selectTab(int index) =>
      FilesWorkspace(tabs: tabs, active: index);

  Map<String, dynamic> toJson() => {
    'tabs': [for (final tab in tabs) tab.toJson()],
    'active': active,
  };
}
