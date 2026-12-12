import Foundation

@main
enum FFNode {
    static func main() {
        let options: Options
        do {
            options = try Options.parse(Array(CommandLine.arguments.dropFirst()))
        } catch let error as Options.ParseError {
            Diagnostic.print(error.message)
            FileHandle.standardError.write(Data((Options.usage + "\n").utf8))
            exit(64)
        } catch {
            exit(64)
        }
        let node = Node(options: options)
        node.run()
        dispatchMain()
    }
}
