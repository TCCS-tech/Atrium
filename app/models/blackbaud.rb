module Blackbaud
  STUDENT_RELATIONS_LIST_ID = 85356

  ROLES = {
    student:     91449,
    friend:      91463,
    grandparent: 91482,
    parent:      91451,
    teacher:     91450
  }.freeze

  ROLE_NAMES = {
    91449 => "student",
    91463 => "friend",
    91482 => "Grandparent",
    91451 => "parent",
    91450 => "teacher"
  }.freeze
end
