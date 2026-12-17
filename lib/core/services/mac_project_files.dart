import 'dart:io';

import 'package:flutter/services.dart';

/// One operation owns a grant. Only paths cross the channel, never bookmarks.
class MacProjectFiles {
  static const _channel = MethodChannel('projector_grid/project_files');
  String? _active;

  Future<T?> _call<T>(String method, [Map<String, Object>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException {
      throw const FileSystemException('Project access unavailable');
    } on MissingPluginException {
      throw const FileSystemException('Project access unavailable');
    }
  }

  Future<String?> pick() => _call<String>('open');

  Future<String?> pickDestination(String name) async {
    // NSSavePanel grants access before a new file can have a bookmark.
    return _active = await _call<String>('save', {'name': name});
  }

  Future<void> _begin(String path) async {
    if (await _call<bool>('beginAccess', {'path': path}) != true) {
      throw const FileSystemException('Project access denied');
    }
    _active = path;
  }

  Future<String> read(String path) async {
    await _begin(path);
    try {
      return await File(path).readAsString();
    } finally {
      if (!await end()) {
        throw const FileSystemException('Cannot release project');
      }
    }
  }

  Future<Directory> replacementDirectory(String path) async {
    if (_active == null) await _begin(path);
    final directory = await _call<String>('replacementDirectory', {
      'path': path,
    });
    if (directory == null || directory.isEmpty) {
      throw const FileSystemException('No replacement directory');
    }
    return Directory(directory);
  }

  Future<bool> end({bool saved = false}) async {
    final path = _active;
    if (path == null) return true;
    _active = null;
    try {
      final result = await _call<bool>('endAccess', {
        'path': path,
        'saved': saved,
      });
      return result == true;
    } on FileSystemException {
      // A transport failure here cannot undo a completed rename.
      return false;
    }
  }
}
