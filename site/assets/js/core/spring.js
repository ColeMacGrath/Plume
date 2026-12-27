/** A damped spring. `response` is roughly the seconds of one swing, as in SwiftUI. */
export class Spring {
  /** `near` is the distance at which it counts as arrived: small for shares, larger for points on a screen. */
  constructor(value, response = 0.5, damping = 1, near = 0.0004) {
    this.value = this.target = value;
    this.speed = 0;
    this.near = near;
    this.tune(response, damping);
  }

  /** Changes how it swings. A movement under way keeps its speed. */
  tune(response, damping) {
    this.stiffness = (2 * Math.PI / response) ** 2;
    this.friction = 4 * Math.PI * damping / response;
  }

  step(seconds) {
    // Small steps keep a stiff spring stable on slow displays.
    const parts = Math.ceil(seconds / 0.008), dt = seconds / parts;
    for (let i = 0; i < parts; i++) {
      this.speed += (this.stiffness * (this.target - this.value) - this.friction * this.speed) * dt;
      this.value += this.speed * dt;
    }
    if (this.moving) return true;
    this.snap(this.target);
    return false;
  }

  get moving() {
    return Math.abs(this.target - this.value) > this.near || Math.abs(this.speed) > this.near * 5;
  }

  snap(value) {
    this.value = this.target = value;
    this.speed = 0;
  }
}
