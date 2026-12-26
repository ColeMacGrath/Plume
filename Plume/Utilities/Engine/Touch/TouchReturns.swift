/// A sign-in that ends on a port of the Mac, which no app on iPhone or iPad waits for.
///
/// Shared code can name the type, but no value of it can exist here.
typealias LoopbackReturn = Never

/// A sign-in that Plume passes back to a checked Mac app.
///
/// On iPhone and iPad such a link goes through the question for ``AppLink`` instead.
typealias ExternalAppCallback = Never
