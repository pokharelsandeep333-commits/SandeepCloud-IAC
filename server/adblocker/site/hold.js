// Loaded before the page is drawn: keeps the hero's entrance still until app.js says the page is ready,
// so a slow first visit still shows the words one by one. If app.js never gets there, it starts by itself.
"use strict";
document.documentElement.classList.add("hold");
setTimeout(() => document.documentElement.classList.remove("hold"), 2500);
