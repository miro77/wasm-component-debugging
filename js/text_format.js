// JavaScript implementation of the demo:polyglot/text-format interface
// declared in wit/polyglot.wit. componentize-js packages this file with the
// StarlingMonkey engine into a component (see build-polyglot.sh).
//
// Debugging: LLDB cannot stop in JavaScript code. In VS Code, start
// "Debug Rust + C++ + JavaScript with JavaScript debugger (polyglot-js)" and
// set breakpoints here as usual. It needs the StarlingMonkey Debugger
// extension (bytecodealliance.starlingmonkey-debugger).

function initial(word) {
  return word.charAt(0).toUpperCase();
}

function capitalize(word) {
  const first = initial(word);
  return first + word.slice(1);
}

export const textFormat = {
  titleCase(text) {
    const words = text.split(" ");
    const result = words.map(capitalize).join(" ");
    return result;
  },

  acronym(text) {
    let letters = "";
    for (const word of text.split(" ")) {
      letters += initial(word);
    }
    return letters;
  },
};
