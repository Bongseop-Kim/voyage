require 'xcodeproj'

project_path = File.join(__dir__, 'Voyage.xcodeproj')
project = Xcodeproj::Project.open(project_path)

# Find targets
app_target = project.targets.find { |t| t.name == 'Voyage' }
test_target = project.targets.find { |t| t.name == 'VoyageTests' }

raise "Could not find Voyage target" unless app_target
raise "Could not find VoyageTests target" unless test_target

# Helper: find or create a group at a path relative to project root
def find_or_create_group(parent_group, components)
  components.reduce(parent_group) do |group, component|
    existing = group.children.find { |c| c.is_a?(Xcodeproj::Project::Object::PBXGroup) && c.display_name == component }
    existing || group.new_group(component, component)
  end
end

voyage_group = project.main_group.find_subpath('Voyage', true)
tests_group  = project.main_group.find_subpath('VoyageTests', true)

# New app files to add
app_files = {
  ['ViewModels'] => [
    'Voyage/ViewModels/CloudKitStoreViewModel.swift',
    'Voyage/ViewModels/OnboardingViewModel.swift',
    'Voyage/ViewModels/AgentListViewModel.swift',
    'Voyage/ViewModels/AgentCreateViewModel.swift',
    'Voyage/ViewModels/InstructionsEditorViewModel.swift',
  ],
  ['Extensions'] => [
    'Voyage/Extensions/VoyageAgent+Hashable.swift',
  ],
  ['Views', 'Agent'] => [
    'Voyage/Views/Agent/AgentStatusBadge.swift',
    'Voyage/Views/Agent/AgentRowView.swift',
    'Voyage/Views/Agent/AgentListView.swift',
    'Voyage/Views/Agent/AgentCreateView.swift',
    'Voyage/Views/Agent/AgentSettingsView.swift',
  ],
  ['Views', 'Log'] => [
    'Voyage/Views/Log/LogRowView.swift',
    'Voyage/Views/Log/LogView.swift',
  ],
  ['Views', 'Onboarding'] => [
    'Voyage/Views/Onboarding/OnboardingItemRow.swift',
    'Voyage/Views/Onboarding/OnboardingChecklistView.swift',
  ],
  ['Views', 'Instructions'] => [
    'Voyage/Views/Instructions/InstructionsEditorView.swift',
  ],
}

# Also add modified files (ContentView.swift, VoyageApp.swift already in project)

app_files.each do |group_path, file_paths|
  group = find_or_create_group(voyage_group, group_path)
  file_paths.each do |rel_path|
    full_path = File.join(__dir__, rel_path)
    next unless File.exist?(full_path)
    # Check if already added
    already = project.files.any? { |f| f.real_path.to_s == full_path rescue false }
    next if already
    file_ref = group.new_reference(full_path)
    app_target.source_build_phase.add_file_reference(file_ref)
    puts "Added to app: #{rel_path}"
  end
end

# New test files
test_files_group = find_or_create_group(tests_group, ['ViewModelTests'])
test_file_paths = [
  'VoyageTests/ViewModelTests/MockCloudKitStore.swift',
  'VoyageTests/ViewModelTests/OnboardingViewModelTests.swift',
  'VoyageTests/ViewModelTests/AgentListViewModelTests.swift',
  'VoyageTests/ViewModelTests/AgentCreateViewModelTests.swift',
  'VoyageTests/ViewModelTests/InstructionsEditorViewModelTests.swift',
]

test_file_paths.each do |rel_path|
  full_path = File.join(__dir__, rel_path)
  next unless File.exist?(full_path)
  already = project.files.any? { |f| f.real_path.to_s == full_path rescue false }
  next if already
  file_ref = test_files_group.new_reference(full_path)
  test_target.source_build_phase.add_file_reference(file_ref)
  puts "Added to tests: #{rel_path}"
end

project.save
puts "Project saved."
