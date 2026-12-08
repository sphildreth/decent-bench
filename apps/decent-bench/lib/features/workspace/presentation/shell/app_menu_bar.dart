import 'package:flutter/material.dart';

import '../../../../app/theme_system/decent_bench_theme_extension.dart';
import '../../application/menu_command_registry.dart';

class NativeAppMenuHost extends StatelessWidget {
  const NativeAppMenuHost({
    super.key,
    required this.registry,
    required this.recentFiles,
    required this.onOpenRecent,
    required this.child,
  });

  final MenuCommandRegistry registry;
  final List<String> recentFiles;
  final ValueChanged<String> onOpenRecent;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PlatformMenuBar(menus: _buildPlatformMenus(), child: child);
  }

  List<PlatformMenuItem> _buildPlatformMenus() {
    return <PlatformMenuItem>[
      PlatformMenu(
        label: 'File',
        menus: <PlatformMenuItem>[
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('file_new'),
              _platformCommandItem('file_open'),
              _platformCommandItem('file_open_project'),
              PlatformMenu(
                label: 'Open Recent',
                menus: recentFiles.isEmpty
                    ? <PlatformMenuItem>[
                        const PlatformMenuItem(label: 'No recent workspaces'),
                      ]
                    : <PlatformMenuItem>[
                        for (final path in recentFiles)
                          PlatformMenuItem(
                            label: path,
                            onSelected: () => onOpenRecent(path),
                          ),
                      ],
              ),
              _platformCommandItem('file_save'),
              _platformCommandItem('file_save_as'),
              _platformCommandItem('file_export_project'),
            ],
          ),
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('file_close'),
              _platformCommandItem('file_exit'),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Edit',
        menus: <PlatformMenuItem>[
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('edit_undo'),
              _platformCommandItem('edit_redo'),
            ],
          ),
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('edit_cut'),
              _platformCommandItem('edit_copy'),
              _platformCommandItem('edit_paste'),
            ],
          ),
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('edit_find'),
              _platformCommandItem('edit_find_next'),
              _platformCommandItem('edit_select_all'),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Import',
        menus: <PlatformMenuItem>[
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('import_excel'),
              _platformCommandItem('import_sqlite'),
              _platformCommandItem('import_sql_dump'),
              _platformCommandItem('import_clipboard_table'),
              _platformCommandItem('import_from_database'),
              _platformCommandItem('import_rerun_last'),
              _platformCommandItem('import_open_wizard'),
              _platformCommandItem('import_batch'),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Export',
        menus: <PlatformMenuItem>[
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('export_results_csv'),
              _platformCommandItem('export_results_json'),
              _platformCommandItem('export_results_parquet'),
              _platformCommandItem('export_results_excel'),
            ],
          ),
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('export_table'),
              _platformCommandItem('export_schema'),
              _platformCommandItem('export_rerun_last'),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'View',
        menus: <PlatformMenuItem>[
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('view_reset_layout'),
              _platformCommandItem('view_toggle_schema'),
              _platformCommandItem('view_toggle_properties'),
              _platformCommandItem('view_toggle_results'),
              _platformCommandItem('view_toggle_status_bar'),
              _platformCommandItem('view_command_palette'),
            ],
          ),
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('view_zoom_in'),
              _platformCommandItem('view_zoom_out'),
              _platformCommandItem('view_zoom_reset'),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Tools',
        menus: <PlatformMenuItem>[
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('tools_run_query'),
              _platformCommandItem('tools_run_buffer'),
              _platformCommandItem('tools_stop_query'),
              _platformCommandItem('tools_format_sql'),
              _platformCommandItem('tools_new_query_tab'),
              _platformCommandItem('tools_options'),
              _platformCommandItem('tools_snippets'),
              _platformCommandItem('tools_entity_relationship_diagram'),
              _platformCommandItem('tools_export_erd_image'),
              _platformCommandItem('tools_saved_queries'),
              _platformCommandItem('tools_data_quality_dashboard'),
              _platformCommandItem('tools_run_quality_profile'),
              _platformCommandItem('tools_manage_quality_profiles'),
              _platformCommandItem('tools_export_quality_report'),
              _platformCommandItem('tools_compare_tables'),
              _platformCommandItem('tools_provenance'),
              _platformCommandItem('tools_workspace_organizer'),
              _platformCommandItem('tools_profiling_history'),
              _platformCommandItem('tools_query_workload'),
              _platformCommandItem('tools_schema_docs'),
              _platformCommandItem('tools_import_lineage'),
              _platformCommandItem('tools_performance_baselines'),
              _platformCommandItem('tools_maintenance_health'),
              _platformCommandItem('tools_schema_evolution'),
              _platformCommandItem('tools_query_workflows'),
              _platformCommandItem('tools_export_masking'),
              _platformCommandItem('tools_global_search'),
            ],
          ),
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('tools_branch_workbench'),
              _platformCommandItem('tools_create_snapshot'),
              _platformCommandItem('tools_create_branch'),
              _platformCommandItem('tools_branch_diff'),
              _platformCommandItem('tools_restore_branch'),
              _platformCommandItem('tools_merge_branch'),
            ],
          ),
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('tools_view_log'),
              _platformCommandItem('tools_query_history'),
              _platformCommandItem('tools_database_statistics'),
              _platformCommandItem('tools_database_doctor'),
              _platformCommandItem('tools_open_web_console'),
              _platformCommandItem('tools_manage_connections'),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: 'Help',
        menus: <PlatformMenuItem>[
          PlatformMenuItemGroup(
            members: <PlatformMenuItem>[
              _platformCommandItem('help_onboarding'),
              _platformCommandItem('help_shortcut_trainer'),
              _platformCommandItem('help_sql_reference'),
              _platformCommandItem('help_docs'),
              _platformCommandItem('help_keyboard_shortcuts'),
              _platformCommandItem('help_about'),
            ],
          ),
        ],
      ),
    ];
  }

  PlatformMenuItem _platformCommandItem(String commandId) {
    final command = registry[commandId];
    if (command == null) {
      return const PlatformMenuItem(label: 'Missing');
    }
    return PlatformMenuItem(
      label: command.checked ? '✓ ${command.label}' : command.label,
      shortcut: command.shortcut?.activator,
      onSelected: command.enabled ? () => registry.invoke(commandId) : null,
    );
  }
}

class AppMenuBar extends StatelessWidget {
  const AppMenuBar({
    super.key,
    required this.registry,
    required this.recentFiles,
    required this.onOpenRecent,
  });

  final MenuCommandRegistry registry;
  final List<String> recentFiles;
  final ValueChanged<String> onOpenRecent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.decentBenchTheme;
    return Container(
      width: double.infinity,
      alignment: Alignment.centerLeft,
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: tokens.menu.background,
        border: Border(bottom: BorderSide(color: tokens.menu.separator)),
      ),
      child: MenuBar(
        style: MenuStyle(
          padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
            EdgeInsets.symmetric(horizontal: 2),
          ),
          backgroundColor: WidgetStatePropertyAll(tokens.menu.background),
        ),
        children: <Widget>[
          SubmenuButton(
            menuChildren: <Widget>[
              _commandItem('file_new'),
              _commandItem('file_open'),
              _commandItem('file_open_project'),
              SubmenuButton(
                menuChildren: recentFiles.isEmpty
                    ? <Widget>[
                        const MenuItemButton(
                          onPressed: null,
                          child: Text('No recent workspaces'),
                        ),
                      ]
                    : <Widget>[
                        for (final path in recentFiles)
                          MenuItemButton(
                            leadingIcon: const Icon(Icons.history, size: 18),
                            onPressed: () {
                              onOpenRecent(path);
                            },
                            child: Text(
                              path,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                child: const Text('Open Recent'),
              ),
              _commandItem('file_save'),
              _commandItem('file_save_as'),
              _commandItem('file_export_project'),
              const Divider(height: 1),
              _commandItem('file_close'),
              const Divider(height: 1),
              _commandItem('file_exit'),
            ],
            child: const Text('File'),
          ),
          SubmenuButton(
            menuChildren: <Widget>[
              _commandItem('edit_undo'),
              _commandItem('edit_redo'),
              const Divider(height: 1),
              _commandItem('edit_cut'),
              _commandItem('edit_copy'),
              _commandItem('edit_paste'),
              const Divider(height: 1),
              _commandItem('edit_find'),
              _commandItem('edit_find_next'),
              _commandItem('edit_select_all'),
            ],
            child: const Text('Edit'),
          ),
          SubmenuButton(
            menuChildren: <Widget>[
              _commandItem('import_excel'),
              _commandItem('import_sqlite'),
              _commandItem('import_sql_dump'),
              _commandItem('import_clipboard_table'),
              _commandItem('import_from_database'),
              _commandItem('import_rerun_last'),
              const Divider(height: 1),
              _commandItem('import_open_wizard'),
              _commandItem('import_batch'),
            ],
            child: const Text('Import'),
          ),
          SubmenuButton(
            menuChildren: <Widget>[
              _commandItem('export_results_csv'),
              _commandItem('export_results_json'),
              _commandItem('export_results_parquet'),
              _commandItem('export_results_excel'),
              const Divider(height: 1),
              _commandItem('export_table'),
              _commandItem('export_schema'),
              _commandItem('export_rerun_last'),
            ],
            child: const Text('Export'),
          ),
          SubmenuButton(
            menuChildren: <Widget>[
              _commandItem('view_reset_layout'),
              const Divider(height: 1),
              _commandItem('view_toggle_schema'),
              _commandItem('view_toggle_properties'),
              _commandItem('view_toggle_results'),
              _commandItem('view_toggle_status_bar'),
              _commandItem('view_command_palette'),
              const Divider(height: 1),
              _commandItem('view_zoom_in'),
              _commandItem('view_zoom_out'),
              _commandItem('view_zoom_reset'),
            ],
            child: const Text('View'),
          ),
          SubmenuButton(
            menuChildren: <Widget>[
              _commandItem('tools_run_query'),
              _commandItem('tools_run_buffer'),
              _commandItem('tools_stop_query'),
              _commandItem('tools_format_sql'),
              _commandItem('tools_new_query_tab'),
              _commandItem('tools_options'),
              _commandItem('tools_snippets'),
              const Divider(height: 1),
              _commandItem('tools_entity_relationship_diagram'),
              _commandItem('tools_export_erd_image'),
              _commandItem('tools_saved_queries'),
              _commandItem('tools_data_quality_dashboard'),
              _commandItem('tools_run_quality_profile'),
              _commandItem('tools_manage_quality_profiles'),
              _commandItem('tools_export_quality_report'),
              _commandItem('tools_compare_tables'),
              const Divider(height: 1),
              _commandItem('tools_branch_workbench'),
              _commandItem('tools_create_snapshot'),
              _commandItem('tools_create_branch'),
              _commandItem('tools_branch_diff'),
              _commandItem('tools_restore_branch'),
              _commandItem('tools_merge_branch'),
              const Divider(height: 1),
              _commandItem('tools_view_log'),
              _commandItem('tools_query_history'),
              _commandItem('tools_database_statistics'),
              _commandItem('tools_provenance'),
              _commandItem('tools_workspace_organizer'),
              _commandItem('tools_profiling_history'),
              _commandItem('tools_query_workload'),
              _commandItem('tools_schema_docs'),
              _commandItem('tools_import_lineage'),
              _commandItem('tools_performance_baselines'),
              _commandItem('tools_maintenance_health'),
              _commandItem('tools_schema_evolution'),
              _commandItem('tools_query_workflows'),
              _commandItem('tools_export_masking'),
              _commandItem('tools_global_search'),
              _commandItem('tools_database_doctor'),
              _commandItem('tools_open_web_console'),
              _commandItem('tools_manage_connections'),
            ],
            child: const Text('Tools'),
          ),
          SubmenuButton(
            menuChildren: <Widget>[
              _commandItem('help_onboarding'),
              _commandItem('help_shortcut_trainer'),
              _commandItem('help_sql_reference'),
              _commandItem('help_docs'),
              _commandItem('help_keyboard_shortcuts'),
              _commandItem('help_about'),
            ],
            child: const Text('Help'),
          ),
        ],
      ),
    );
  }

  MenuItemButton _commandItem(String commandId) {
    final command = registry[commandId];
    if (command == null) {
      return const MenuItemButton(onPressed: null, child: Text('Missing'));
    }
    return MenuItemButton(
      leadingIcon: Icon(command.icon, size: 16),
      trailingIcon: command.checked
          ? const Icon(Icons.check, size: 16)
          : const SizedBox.shrink(),
      shortcut: command.shortcut?.activator,
      onPressed: command.enabled
          ? () {
              registry.invoke(commandId);
            }
          : null,
      child: Text(command.label),
    );
  }
}
