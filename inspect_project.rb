require 'xcodeproj'

project_path = File.join(__dir__, 'Voyage.xcodeproj')
project = Xcodeproj::Project.open(project_path)

puts "=== Main Group Children ==="
project.main_group.children.each do |child|
  puts "  #{child.class.name}: #{child.display_name}"
end

puts "\n=== All Groups ==="
project.main_group.recursive_children.each do |child|
  puts "  #{child.class.name}: #{child.display_name} (path: #{child.respond_to?(:path) ? child.path : 'N/A'})"
end
