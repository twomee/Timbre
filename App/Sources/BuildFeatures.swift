/// Features chosen when the app is built. `make package AUTOEQ_SEARCH=0`
/// (App/Makefile) defines TIMBRE_NO_AUTOEQ_SEARCH: the owner's kill switch
/// for AutoEq search, in case AutoEq or a measurement source objects.
enum BuildFeatures {
    #if TIMBRE_NO_AUTOEQ_SEARCH
        /// No search, no AutoEq requests, no new-headphones offer. Importing a
        /// file or pasted text, and the CORRECTION row, still work.
        static let autoEqSearch = false
    #else
        static let autoEqSearch = true
    #endif
}
