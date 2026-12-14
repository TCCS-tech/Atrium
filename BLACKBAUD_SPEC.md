# Blackbaud Import Spec

We want to add a Blackbaud Import page to the Tools page that will allow us to import guardian and student data nightly from Blackbaud SKY API. 

Docs for API authorization flow: https://developer.blackbaud.com/skyapi/docs/authorization/auth-code-flow/confidential-application/tutorial

See script/sky_api.rb for a CLI implementation. For the tools page, the OAuth2.0 callback route we have registered with SKY is  https://visitor.tccs.org/api/auth/callback/blackbaud

So an admin user will go to the Blackbaud Import page and go through the OAuth flow, and then we need to store the authorization code in the DB for future use when we need to refresh our token. Use the app_settings table for this.

# Blackbaud Import Flow V2
The Blackbaud Import page should have an import button, and a text box to display logging and progress info to the user.

We will start by importing all students. We do this by calling the API for a custom advanced List, GET https://api.sky.blackbaud.com/school/v1/lists/advanced/85356 and paginating until all records are received (see script/sky_api.rb for an implementation). Note that we are on a memory constrained production server, so process each page on its own. After an import has fully completed, any blackbaud_students records in the DB that were not in the import, should have their archived column set to current datetime. 

Each record from the custom list looks like: 

{
  "Student_UserID": "5888393",
  "Student_Firstname": "Arya",
  "Student_Lastname": "Aclan",
  "Student_GradYear": "2036",
  "Student_Gender": "Female",
  "Student_Record_Type": "Student",
  "Relationship_Student": "Grandchild",
  "Related_UserID": "5891369",
  "Related_User_Firstname": "Sally",
  "Related_User_Lastname": "Goya",
  "Related_User_Gender": "Female",
  "Relationship_Related_User": "Grandparent",
  "Related_NoContact": "False"
}

## blackbaud_students table
bb_id bigint Blackbaud ID unique not null
firstname string not null
lastname string not null
grad_year int not null
archived datetime (NULL means not archived)

## blackbaud_student_relations table
student_bb_id bigint not null
relation_bb_id bigint not null
relationship string not null (from Relationship_Related_User (Grandparent, Parent, etc))
no_contact bool not null default false
(dual primary key relation_bb_id student_bb_id)

## blackbaud_relations table
bb_id bigint Blackbaud ID unique not null
firstname string not null
lastname string not null
index on firstname and lastname
