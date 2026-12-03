# Atrium App
Visitor management system for a single location school (Tri-City Christian School)

# Visual Identity
See https://extcare.tccs.org/ for an example of colors and school logo

## Tech Stack
* Rails 8, Propshaft, importmaps, Hotwire on, no build step
* Bootstrap CSS for UI
* Postgres for DB (using Docker)
* Mise for tools (ruby, etc)
* Justfile instead of Makefile


# Requirements

Use Rails to build a mobile first web app called `Atrium` built using Rails techniques for no-build JS
Google SSO
Timezone for the database should be USA Pacific. Do not store dates times in UTC.
There are 2 roles, Admin and User. Only Admin role can access the Admin Page. User can access the Siginin page.
Neon postgres database
Sex offender API check
Blacklists of people not allowed on campus
collect visitors phone and email (optional)
badge printer (brother?)

## Admin Section
view all visitors, search and filter capability
easily view all currently on-campus visitors, and optionally SMS message them all
reprint badge
force signout of a visitor
auto-checkout visitors at end of day
maintain blacklist of firstname, lastname, DOB (optional), phone (optional)
Users table: firstname, lastname, phone, email, company, user_type

user_type: employee, vendor, guardian

# Signin Flow
Visitor uses an iPad (or Android) tablet at the front desk, and scans the back of their driver license or other ID card. Use a library to decode the barcode and identify the visitor. If the visitor has never signed in before, then create a user record for them by also capturing phone number, email and the front of the license, and use an LLM api call to crop just the photo of the visitor for use when printing them a badge. On subsequent visits, the visitor only needs to scan the back of the id card. Once identified, the system will use API calls to sex offender databases, and also check a local blacklist of names. If the user is blacklisted the app should play an audible alert and turn the screen red, and say they must wait for admin. The admin will have the Atrium App backend open on their desktop, and will be able to see a log of all signins. This should update live using standard Rails techniques. The Admin will be able to override the blacklist and allow the checkin. Once the visitor has sucessfully signed in, we need to print a badge from a Brother badge printer. Not sure how to best do this, should we print from ipad? or should the front desk person have a desktop PC plugged into the printer? Needs to be very robust and not require lots of IT help.
