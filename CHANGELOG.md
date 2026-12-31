# Changelog

## 1.0.2

- **Longer weekly goals**: a goal for the week can be up to 112 hours. It stopped at 16, the limit for a day. By ichmowgli (#5).

## 1.0.1

- **See what the time counts as**: the current activity shows its tag and the tag's total for today, in the menu bar panel and on the day page. While tags follow the rules, the tag they arrive at is marked in the row of tags. A tag set by hand or by a session says so.
- Right after a session ended, Automatic could still name the tag of the session. It names what the rules say.

## 1.0.0

- **One page for the day**: what was spread over Overview and the old Timeline is on one page. The day's total, the time per hour and a ribbon in the colours of your tags are at the top; click a stretch or drag over a part of the ribbon and everything below is about that part. Four views share the page: Summary, Top to bottom, Lanes and Records.
- **Timeline page**: the 24 hours from top to bottom, and side by side what went on at the same time: the app in front, its pages and files, windows on screen, sound, calls and the calendar. Point at a moment to read all of it; zoom in for short visits. As a list, the day is one line per stay with its times and what ran alongside.
- **Every visit to a web page** is listed with when it was opened and left and how long it took, with visits and time per site. Files work the same way.
- **Search all days**: find when a page, file or window was last open, and how much time went into it.
- **When a tag was done**: click a tag to get its stretches with their times.
- **Tabs for your Macs** at the top of the pages, with the time on each and the time two were in use at once.
- **More accurate**: up to two seconds were lost at every change of app, page or window, which added up to minutes on a busy day. Records now follow each other without a gap. Every browser that opens web pages is recognised, not only the well-known ones, and two tabs with the same title are told apart.
- **Faster with a lot of data**: with almost 300,000 records, most pages and days open two to seven times as fast, and reports no longer hold up the window.
- **A new menu bar panel**, in the style of the panels of macOS. The icon in the menu bar is the line of the app icon, dimmed while recording is paused.
- **Icons**: apps that are not on this Mac, and web sites, have a coloured tile with their first letter instead of a blank sheet.
- **What your time counts as, one click away**: the tags are a row at the top of the day and in the menu bar panel. Click Study and everything counts as Study until you click again; Automatic goes back to the rules. New tags, names, colours and goals are changed in the same row.
- **Undo**: every change to records, tags, rules, goals, sessions and projects can be undone and redone with Command-Z and Shift-Command-Z.
- **Correct records**: change the time of a record, split it, merge several, or select many and give them one tag or delete them.
- **Time away**: write down what you did in a gap. After 10 minutes to 5 hours away Trace asks, in its window and in the menu bar; switch it off under Settings.
- **Rules**: a rule can have several conditions, shows what it would have matched in the last 30 days, and can be changed after it was made. Trace offers a rule for what you keep tagging by hand. The Rules page can be searched.
- **Projects** can be renamed, merged, added by hand and given sites.
- **Plan and reality**: each event of the calendar beside what you did during it.
- **Weekly goals**, next to daily ones, and optional notifications when a goal is met or a limit is nearly used up.
- **Shortcuts**: global keys to open Trace and to start or stop a session, and `trace://` addresses for the Shortcuts app and scripts.
- **Backups**: a weekly copy of the database, and backup and restore of everything as one file.
- **Check for new versions**: off by default. When on, Trace asks GitHub for the newest version number at launch and sends nothing about you.
- **Fairer comparisons**: today is compared with yesterday up to the same time, a week or month still running with the same days of the one before, and nothing is compared with a period Trace was not in use for.
- **Deep work** counts the time actually spent focused, without the short interruptions in between.
- **Colours**: tag colours were chosen anew so that they differ from the accent colour and are easier to tell apart, also with colour blindness. Text on coloured blocks is easier to read.
- **Less small print**: explanations that repeated a title are gone or show when the pointer rests on it.

## 0.4.4

- **A new look**: the controls are black, white and greys, so the colours of your tags are what stands out, and red marks the present moment, as in Calendar. Raised cards are kept for what a page is about; the rest sits on the page with more room, and small text is no longer squeezed.
- **Overview**: the day is one ribbon in the colours of your tags, with the hours under it and a red line at the present moment. Click a stretch to see its records. Below it: each tag's time and share, what is in front right now with a running session and the next calendar event, goals, where the time went (apps, documents and sites, projects), time per hour, focus and the activity log. The menu bar panel shows the same ribbon.
- **Tag names per language**: a tag can have a name in each language, so a tag you call 开会 in Chinese can be Meetings in English. Renaming a built-in tag in one language no longer changes it in the others; a name you gave before is kept for the language it was written in. Click a tag's name on the Tags page to rename it.
- **Rules** are grouped by tag, with the matches of the week. **Tag** cards lead with the week's time. **Settings** are grouped as in System Settings, and their descriptions are no longer cut off.

## 0.4.3

- **Calendar**: a new Calendar page shows the events of the calendars on your Mac (iCloud, Google, Outlook and any other account added in System Settings) beside what Trace recorded. By day, the 24 hours run from top to bottom with the plan on the left and what happened on the right; by week, seven days side by side; by month, each day with its events and its recorded time; by year, twelve small months. Click an event to see how the time during it was spent. The same events appear as lanes at the top of the day in lanes. Off until you turn it on; macOS asks for calendar access at that moment. Trace only reads events, stores none of them, and still makes no network connections: the accounts are synced by macOS.
- **Menus and shortcuts**: the pages are in the View menu with Command-1 to Command-7, next to Previous Day (Command-[), Next Day (Command-]) and Go to Today (Command-T). Command-F goes to the search field. A new Sessions menu starts and stops a session and pauses recording (Shift-Command-P).
- **Narrower window**: the sidebar can be hidden from its own button, the View menu or Control-Command-S, and the window can be as narrow as 720 points; rows of cards fold into one column when there is no room for two.
- **VoiceOver**: charts read out their values. Every hour, day, month and block of the timeline is an item of its own with its time per tag, instead of the whole chart being one unnamed picture.
- **Fixed**: in a short window the sidebar no longer slides up under the window's close, minimize and zoom buttons; the list of the day's tags shows as many as fit instead.
- **Fixed**: the hour labels under "App switches per hour" were 9 points, below the smallest size macOS text should have; they are 10 now.
- **Command line**: Trace.app now contains `trace`, a read-only tool for a terminal or a script. `trace report`, `trace events`, `trace sessions` and `trace tags` answer for today or any period, as text, JSON or CSV, and can be narrowed to a tag, an app or a project. See the README for how to link it into your `PATH`.

## 0.4.2

- **Fixed**: after midnight, the menu bar and the main window went on showing the day before as today, with a total that no longer moved, until Trace was restarted. Trace now moves on to the new day by itself. Nothing was lost: the time was always recorded under the right day.

## 0.4.1

- **Fixed**: after starting a session from the menu bar, the panel stayed as tall as the list of tags had been, with its contents adrift in a large translucent area away from the menu bar. The panel now shrinks back to fit.

## 0.4.0

- **Sessions notice when you leave**: forgetting to stop a session no longer spoils it. Away for under 15 minutes changes nothing; 15 minutes to 2 hours is left out and the session goes on; longer, or a Mac asleep for 30 minutes, ends the session at the moment you left. Trace says what it did and one click takes it back. Switch it off under Settings to let sessions run until you stop them.
- **Tag time afterwards**: forgot to start a session? Pick a period in the timeline and choose Count as…, or add a past session on the Focus page. Everything in that time counts as the tag.
- **Tags by app and site**: a new tag is set up by ticking apps installed on this Mac and typing sites, with a one-click pick for meeting apps and sites. Any tag, built-in or your own, can be renamed and given more apps and sites from its menu.
- **Menu bar**: starting a session unfolds inside the panel. The menu it used before closed by itself before a tag could be clicked.
- **Telegram**: time is shown per chat in Telegram for Mac. Switch it off under Settings › What is recorded. Thanks to David Ange.
- **Russian**: the whole app is available in Russian. Thanks to David Ange.

## 0.3.0

- **Faster**: switching between the timeline views no longer stalls. Tag rules are worked out once per record instead of on every redraw.
- **New look**: softer tag colours, lighter cards, quieter buttons and search fields, a translucent sidebar, and short animations when switching pages and views. The menu bar panel sits on the plain menu background.
- **Less small print**: the explanations next to section titles now show when the pointer rests on the title. Deleting a session asks first and says there what happens to its records.
- **Tags in the sidebar**: click a tag to open the timeline for that tag alone; click it again to show everything. The tag buttons now sit above every timeline view and include untagged time.
- **Guide**: five short pages after setup on what Trace does and where to look. Open it again from Help › Show the guide.
- **Chinese**: the lanes view is now called 轨迹.
- **License**: from this version Trace is released under GPL-3.0. Earlier versions remain under the MIT license.

## 0.2.1

- **All open apps**: besides the app in front, Trace now notes every app that is open while you are at the Mac and whether its window is on screen. The lanes view gets one lane per open app, solid while a window was on screen and faint while it was out of sight. It does not add to tracked time and can be switched off under Settings › What is recorded.
- **Menu bar panel**: redrawn to look like a system menu, on the translucent menu background with no frame around it. It now also lists what is on a call, playing sound, on screen and open out of sight, and says why when there is no current activity (Trace itself is in front, or no keyboard or mouse input).
- **Fixed**: clicking a button at the top of a page could nudge the window, because the buttons reached into the strip that drags the window. Pages now start below it.
- **Fixed**: with Trace's own window in front, the panel kept showing the previous app with a running clock although nothing was being recorded.

## 0.2.0

- **Lanes**: the day as a Gantt-style chart, one lane per tag or app, with sound, calls and each Mac underneath.
- **Sound and calls**: Trace notes which apps play sound or use the microphone, also in the background. While the app in front is making sound you are no longer counted as away.
- **Focus**: deep work time, app switches per hour and what interrupted you, on the overview. Each tag counts as focus, neutral or distraction.
- **Goals**: a daily target or limit per tag, shown as rings with streaks.
- **Sessions**: press Start and pick a tag; until you stop, everything counts as that tag. Open-ended or timed, from the new Focus page, the sidebar or the menu bar.
- **Being away**: a call, or sound from the app in front, keeps you counted as present; background sound can be made to count too. Away rows say what was playing.
- **Settings**: every installed app is listed with a switch to leave it out, most used first; the Sync pane shows clearly when the last sync finished and when the next is due.
- **Window and Dock**: closing the window leaves Trace recording in the menu bar without showing as running in the Dock; clicking the Dock icon or opening the app again always brings the window back. It quits only from the menu bar panel or with Command-Q.
- **Projects**: time per project, found from the folder each file is in.
- **Review**: a few sentences on each week and month compared with the one before.
- **Year calendar**: one square per day; click a day to open it.
- **Sync folder** (optional, off by default): keep several Macs in step, or keep a backup, through any folder that is synced for you, such as iCloud Drive. Each Mac writes its own records and reads the others'; tags and rules are shared. A menu in the sidebar shows all Macs together or one at a time. Macs can be named, reports show time per Mac, and simultaneous use on two Macs is drawn side by side.
- **Wider built-in tags**: about 180 more common apps and sites are recognised out of the box, including QQ, WeCom, DingTalk, Feishu, Tencent Meeting, NetEase Cloud Music, JetBrains IDEs, Zotero, Obsidian, Notion and Adobe apps. Existing installs receive the additions once.

## 0.1.0

First public release.

- **Automatic recording** of the frontmost app, window title, document path and page address, every two seconds, merged into one record per stay. Time away from the keyboard and mouse is left out.
- **Overview** of the day: total time, share by tag, time per hour, a two-lane timeline and the most used apps.
- **Timeline** that expands tag › app › file or site › page, with the day laid out top to bottom. Click a session or drag across a period to sum up only that part of the day.
- **Records** view that lists every stay, grouped into sessions, with an inspector for the selected record.
- **Tags**: eight built-in tags that work without setup, custom tags, rules on app, app category, file path, URL or window title, and tagging single records by hand.
- **Reports** by week, month and year, with active hours, top sites and top files, and CSV export.
- **Privacy controls**: turn off window titles, file paths or web addresses, exclude apps, pause recording, erase all records. All data stays in a local SQLite file.
- Light and dark appearance, English and Simplified Chinese, a menu bar panel, launch at login.
- Universal build for Apple silicon and Intel, signed with Developer ID and notarized by Apple. Requires macOS 14 or later.
