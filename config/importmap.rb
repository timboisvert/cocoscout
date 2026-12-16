# frozen_string_literal: true

# Pin npm packages by running ./bin/importmap

pin "application"
pin "page_mode"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "@hotwired--stimulus.js" # @3.2.2
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
# The seat chart designer: loaded only on its own page (seat_designer_controller.js imports it when it connects).
pin_all_from "app/javascript/seat_designer", under: "seat_designer", preload: false
pin "trix"
pin "@rails/actiontext", to: "actiontext.esm.js"
pin "chart.js", to: "chart.js" # @4.4.1 - ESM wrapper
pin "chart.umd.js", to: "chart.umd.js" # Chart.js UMD build
pin "@hotwired/hotwire-native-bridge", to: "@hotwired--hotwire-native-bridge.js" # @1.2.2
pin "leaflet", to: "https://unpkg.com/leaflet@1.9.4/dist/leaflet-src.esm.js"
# Door QR scanning; imported only when the camera starts (door_controller.js).
pin "qr-scanner", to: "https://cdn.jsdelivr.net/npm/qr-scanner@1.4.2/qr-scanner.min.js", preload: false
# Scan to pay with no connection: the page draws the pay link's QR code
# itself. door_controller.js imports it as soon as the page for working the
# door opens, so it is there once the connection goes.
pin "qrcode-generator", preload: false # @2.0.4
