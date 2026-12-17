import { Controller } from "@hotwired/stimulus"

// A menu item that runs a script on the page and is not a link
// (shared/_action_menu_items, an item with no path): its menu has done its
// job once the item is pressed, so the dropdown, or the sheet on a phone,
// closes before the item's own action runs.
export default class extends Controller {
  close() {
    // Only the menu: a dropdown can sit in a window of its own, a sheet too,
    // and that window stays.
    const menu = this.element.closest("[data-dropdown-target='menu'], [data-sheet]")
    menu?.classList.add("hidden")
  }
}
