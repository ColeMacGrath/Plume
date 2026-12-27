/** One media query, such as Reduce Motion or Dark Mode, that tells others when it changes. */
export class Preference {
  #query;

  constructor(query) {
    this.#query = matchMedia(query);
  }

  get on() {
    return this.#query.matches;
  }

  changed(action) {
    this.#query.addEventListener('change', action);
  }
}
