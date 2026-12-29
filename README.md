# Akoko Hangout

Interactive community hangout web app featuring:

- **Pictures & Live Feed** — Zero-`FileReader` image uploads (`createImageBitmap` / `URL.createObjectURL` / `arrayBuffer` fallbacks), filters, reactions, comments, search, and lightbox.
- **Live Visualizer** — Animated `<canvas>` stage (Floating Collage, Slideshow Reel, Kinetic Mosaic, Orbit Wave), PNG snapshots, and live analytics charts.
- **Private Username & Password Accounts** — Salted SHA-256 client-side password hashing; no email or verification code required.
- **Anonymous by Default + Reveal Identity** — Members appear under anonymous aliases until they decide to reveal their identity globally or inside a specific 1-on-1 chat.
- **15-Friend Cap with Swap Flow** — Each member can add up to 15 friends; adding more requires unfriending the same overflow count.
- **Owner-Created Chat Rooms & Private 1-on-1 DMs** — Only the owner (`owner`) can create/delete public chat rooms; any two members can exchange private messages, pictures, and short videos (max 3:00).
- **Marketing Studio & Tools** — Live PNG Flyer Generator, Event Manager, Ready Social Captions, Countdown Timer, Poll Maker, Bill Splitter (`₦` / `$` / `£` / `€`), and Group Invite Builder.

## Live App

**https://alfryd.github.io/akoko-hangout/**

## Sample Logins (local browser storage)

- **Owner (can create rooms):** username `owner` · password `akoko2026`
- **Sample members:** `anon_01` … `anon_20` · password `akoko123`

> Note: This static build stores accounts, friends, pictures, and chats locally in each visitor's browser (`localStorage`). Short DM videos play in-session.
