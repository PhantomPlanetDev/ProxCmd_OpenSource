import Foundation

struct CuratedDictionary: Identifiable, Equatable {
    let fileName: String
    let name: String
    let family: KeyFamily
    let sha256: String
    var iclassMode: IClassKeyCheckMode? = nil

    var id: String { fileName }
    var sourceURL: URL {
        URL(string: "https://raw.githubusercontent.com/RfidResearchGroup/proxmark3/" +
            "dc0110c29d320e04b37ea436ee2924901407ae72/client/dictionaries/" + fileName)!
    }
}

enum CuratedDictionaryCatalog {
    static let sources: [CuratedDictionary] = [
        CuratedDictionary(fileName: "iclass_elite_keys.dic", name: "iCLASS Elite keys",
                          family: .iclass,
                          sha256: "9fc6038e01a08f8cf4e07e7f8206648e7ca09e2f59eaa7ac41af84f30b53ab68", iclassMode: .elite),
        CuratedDictionary(fileName: "mfulc_hw1.dic", name: "Ultralight C hardware keys",
                          family: .ultralightC,
                          sha256: "7f8ad3c9ced1b703f9416cdb74ea9eb028e2ab5decd39fbc77fe9ec29654f1c7"),
        CuratedDictionary(fileName: "mfulaes_hw2.dic", name: "Ultralight AES hardware keys",
                          family: .ultralightAES,
                          sha256: "3b1af64f1403efeec88cf7d9bdcd610fcd5a1bc958d235b9f15f4cef9942919e")
    ]
}
