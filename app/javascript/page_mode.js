// Says which side of CocoScout the page was drawn for (the body's data-mode:
// my or production) with every request Turbo makes from it, so a page that
// belongs to neither side opens on the one the person is looking at. The
// server's half is PageMode (app/services/page_mode.rb).
document.addEventListener("turbo:before-fetch-request", (event) => {
    const mode = document.body?.dataset.mode
    const url = event.detail.url
    if (!mode || (url && new URL(url, window.location.href).origin !== window.location.origin)) return
    event.detail.fetchOptions.headers["X-CocoScout-Mode"] = mode
})
