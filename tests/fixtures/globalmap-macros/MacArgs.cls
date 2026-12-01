Class Kit.MacArgs Extends %RegisteredObject
{

ClassMethod Multi()
{
    do $$$AssertEquals(^K(1),
        $get(^K(2)))
    set a = $$$Wrap(^L("x"), $$$Inner2(^M(9)))
}

ClassMethod Kill()
{
    do $$$AssertTrue($data(^N(1)))
    kill ^N
}

}
