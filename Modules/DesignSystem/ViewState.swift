public import SwiftUI

/// Alias vers le property wrapper `SwiftUI.State`.
///
/// Dans le SDK de macOS 27, `@State` est une **macro** dont l'implémentation
/// (SwiftUIMacros) n'est livrée qu'avec Xcode. En passant par un alias de type,
/// on utilise directement le property wrapper `State<Value>`, qui fonctionne
/// avec les seuls Command Line Tools. Comportement identique à `@State`.
/// Quand Xcode sera installé, on pourra revenir à `@State` par un simple rechercher/remplacer.
public typealias ViewState<Value> = SwiftUI.State<Value>
