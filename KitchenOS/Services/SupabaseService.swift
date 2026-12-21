//
//  SupabaseService.swift
//  KitchenOS
//
//  Created by Daniel Gergely on 3/21/26.
//

import Foundation
import Supabase

/// nil when the build has no Supabase config; publishing then fails with an error.
let supabase: SupabaseClient? = {
    guard let url = Secrets.supabaseURL, let key = Secrets.supabasePublishableKey else { return nil }
    return SupabaseClient(supabaseURL: url, supabaseKey: key)
}()

enum SupabaseConfigError: LocalizedError {
    case missing
    var errorDescription: String? { "The Recipe Store is not configured in this build." }
}

func requireSupabase() throws -> SupabaseClient {
    guard let supabase else { throw SupabaseConfigError.missing }
    return supabase
}
