# Feather game

Pass the time on a page that can’t load, in a small game drawn entirely by Metal.

## Overview

A flock of feathers writes at the ink that comes down the left lane. In the right lane, gates change the size of the flock and letters bring the next tool. There is one endless round that gets harder until it is lost. The game is an extra. It must never slow the browser, distract from a page or weaken a protection.

### Ways in

``RecoveryPage`` offers a quiet button when Plume is offline, when a website can’t be reached and when a page doesn’t exist. Every other page of ``PageFailure`` stays without it, because a warning or a stopped page needs the person’s attention.

Two more ways work at any time:

- ``GameWord`` in the address field, the start page or the command bar: type `plume:play` and press Return.
- Five taps in Settings. On iPhone and iPad they go on the version, on the Mac on the feather in General. The feather wiggles more with each tap and bursts with the last. On iPhone and iPad it first comes with the third tap, so nothing hints at it before. With Reduce Motion the game opens without the wiggle and the burst. ``SecretTaps`` counts the taps and starts over after two seconds.

The word isn’t an address. ``WebAddress`` refuses it, so Plume never requests it, searches for it or saves it in the history. Plume registers no link of that kind with the system. Only the fields that a person types in compare their text with it, after Return. Websites, links from other apps, extensions, Home Screen actions and Visit copied site never reach that code. Keep it that way.

### Where it opens

On the Mac ``GameWindow`` is a window of its own, because Settings has no page to cover. On iPhone and iPad ``GameView`` covers the window. A link from another app and a Home Screen action close it like any other page of the app. Locking private browsing closes it too.

### What stays on the device

``FlockStore`` keeps the waiting game and the best score in the app’s settings. They hold only numbers of the game and never leave the device. The game pauses and saves when its window isn’t active any more. The saved game counts as untrusted: ``FlockStore`` refuses one that is too long, damaged or outside the rules, and a new game starts. ``GameMode`` decides whether anything is kept. A game opened from private browsing reads and writes nothing.

### How it draws

``FlockGame`` holds the rules without a clock, input or drawing. It moves in equal steps, so the same seed and moves always give the same game. ``FlockRenderer`` draws one shadow pass and one picture from solids that it works out when the game opens. There are no pictures, sounds or downloads. ``FlockCanvas`` turns the draw loop off whenever the game waits.

Nothing of the game exists until a person opens it. Closing it frees all of it.

### Controls and accessibility

The score and Pause stay near the path, clear of the window buttons. ``FlockWindowReader`` reads the overlapping corners as the window changes. ``FlockField`` makes room for them without moving the lanes or changing where a touch lands. Pause shows its name beside the symbol when there’s room.

Choose **Close game** while paused or after losing to return to the page or Settings. A paused game still waits next time outside private browsing. The corner close button on iPhone and iPad and the Mac’s window controls also work. In a short window the choices can sit beside the message. Scroll if larger text needs more room.

A finger or the pointer sends the flock to its place. The arrow keys or A and D push it, Space and Return start or pause, and Escape pauses and then closes. VoiceOver meets the path as a slider with two lanes. Reduce Motion leaves out splashes, flashes and the last scene. Increase Contrast strengthens edges. On a partly folded iPhone Duo the path and the words stay on separate sides of the fold.
