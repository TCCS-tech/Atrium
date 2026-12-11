# Blackbaud Import Spec

We want to add a Blackbaud Import page to the Tools page that will allow us to import guardian and student data nightly from Blackbaud SKY API. 

Docs for API authorization flow: https://developer.blackbaud.com/skyapi/docs/authorization/auth-code-flow/confidential-application/tutorial

See script/sky_api.rb for a CLI implementation. For the tools page, the OAuth2.0 callback route we have registered with SKY is  https://visitor.tccs.org/api/auth/callback/blackbaud

So an admin user will go to the Blackbaud Import page and go through the OAuth flow, and then we need to store the authorization code in the DB for future use when we need to refresh our token. Use the app_settings table for this.

# Blackbaud Import Flow
The Blackbaud Import page should have an import button, and a text box to display logging and progress info to the user.

Roles: (hardcode in the Ruby code)
91449 student
91463 friend
91482 Grandparent
91451 parent
91450 teacher

We will start by importing all students. We do this by calling /school/v1/users?roles=91449 and paginating until all records are received. Note that we are on a memory constrained production server, so process each page on its own. After an import has fully completed, any records in the DB that were not in the import, should have their archived column set to current datetime.

## blackbaud_students table
bb_id bigint Blackbaud ID unique not null
firstname string not null
lastname string not null
dob date not null
email string not null
archived datetime (NULL means not archived)



relationship_type_id enum: NOT_SET , StepParent_StepChild , GrGrandParent_GrGrandChild , Guardian_Ward , AuntUncle_NieceNephew , Grandparent_Grandchild , Parent_Child , Custodian_Student , Consultant_Student , Caretaker_Charge , SpousePartner_SpousePartner , StepSibling_StepSibling , ExHusband_ExWife , Associate_Associate , HalfSibling_HalfSibling , Husband_Wife , Spouse_Spouse , Sibling_Sibling , Cousin_Cousin , Friend_Friend
